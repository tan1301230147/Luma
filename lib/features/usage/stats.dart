import '../../action_glyph.dart';
import '../../popover.dart';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../../style.dart';
import '../../meter.dart';
import 'details.dart';
import 'cost_lines.dart';
import 'period.dart';
import 'dart:async';
import 'package:flutter/services.dart';

class Stats extends StatefulWidget {
  final Ledger ledger;
  const Stats(this.ledger, {super.key});
  @override
  State<Stats> createState() => _StatsState();
}

class _StatsState extends State<Stats> {
  Period period = const Period();
  int tab = 0;
  late final Timer tick;
  @override
  void initState() {
    super.initState();
    tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (period.live && mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    tick.cancel();
    super.dispose();
  }

  String? provider, model, state, code;
  int? selected;
  Widget trigger(
    String label,
    String value,
    Future<void> Function(BuildContext) open, {
    bool active = false,
    ActionGlyph? leading,
    bool iconOnly = false,
  }) {
    final color = active ? context.accent : context.ink;
    return Builder(
      builder: (anchor) => Semantics(
        button: true,
        label: iconOnly ? label : null,
        child: InkWell(
          key: ValueKey('trigger-$label'),
          borderRadius: BorderRadius.circular(16),
          onTap: () => open(anchor),
          child: Container(
            alignment: Alignment.center,
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (leading != null)
                  ActionIcon(leading, size: iconOnly ? 20 : 18, color: color),
                if (!iconOnly) ...[
                  if (leading != null) const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: color,
                      ),
                    ),
                  ),
                  if (leading == null)
                    ActionIcon(
                      ActionGlyph.down,
                      size: 16,
                      color: context.secondary,
                    ),
                ] else if (active)
                  Icon(Icons.circle, size: 6, color: color),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget filter(
    String label,
    String? value,
    Iterable<String> options,
    ValueChanged<String?> change,
  ) {
    return trigger(label, value ?? label, (anchor) async {
      final values = <String?>[null, ...options.toSet()];
      final i = await popover<int>(
        anchor,
        Builder(
          builder: (ctx) => MenuList([
            for (final (index, v) in values.indexed)
              MenuRow(
                v ?? '全部$label',
                () => Navigator.pop(ctx, index),
                checked: value == v,
                icon: v == null
                    ? const ActionIcon(ActionGlyph.grid)
                    : label == '供应商'
                    ? Brand(v, size: 19)
                    : const ActionIcon(ActionGlyph.layers),
              ),
          ]),
        ),
        width: label == '模型' ? 244 : 196,
      );
      if (i != null && mounted) {
        setState(() {
          selected = null;
          change(values[i]);
        });
      }
    }, active: value != null);
  }

  Widget toolbar(DateTime first, List<RecordRow> all) {
    final date = trigger(
      '日期',
      period.label,
      (anchor) async {
        final kind = await popover<int>(anchor, PeriodMenu(period), width: 340);
        if (kind == null || !anchor.mounted) return;
        final result = kind == -2
            ? await popover<Period>(
                anchor,
                PeriodPicker(period, first),
                width: 396,
              )
            : Period(kind);
        if (result != null && mounted) {
          setState(() {
            period = result;
            selected = null;
          });
        }
      },
      active: true,
      leading: ActionGlyph.calendar,
    );
    final vendors = filter(
      '供应商',
      provider,
      all.map((r) => r.provider),
      (v) => provider = v,
    );
    final models = filter(
      '模型',
      model,
      all.map((r) => r.model),
      (v) => model = v,
    );
    final more = trigger(
      '状态与状态码',
      '',
      (anchor) async {
        final codes =
            all.map((r) => r.data['status']).whereType<int>().toSet().toList()
              ..sort();
        final result = await popover<(String?, String?)>(
          anchor,
          _StatusMenu(state, code, codes),
        );
        if (result != null && mounted) {
          setState(() {
            selected = null;
            state = result.$1;
            code = result.$2;
          });
        }
      },
      active: state != null || code != null,
      leading: ActionGlyph.filters,
      iconOnly: true,
    );
    Widget rule() => Container(color: context.line, width: 1, height: 16);
    return Material(
      color: context.card,
      borderRadius: BorderRadius.circular(20),
      child: LayoutBuilder(
        builder: (ctx, c) {
          final big = c.maxWidth < MediaQuery.textScalerOf(ctx).scale(275);
          if (big) {
            return Column(
              children: [
                Row(
                  children: [
                    Expanded(child: date),
                    rule(),
                    SizedBox(width: 56, child: more),
                  ],
                ),
                Row(
                  children: [
                    Expanded(child: vendors),
                    rule(),
                    Expanded(child: models),
                  ],
                ),
              ],
            );
          }
          return Row(
            children: [
              Expanded(flex: 12, child: date),
              rule(),
              Expanded(flex: 10, child: vendors),
              rule(),
              Expanded(flex: 10, child: models),
              rule(),
              SizedBox(width: 48, child: more),
            ],
          );
        },
      ),
    );
  }

  Widget block(Widget child) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: context.card,
      borderRadius: BorderRadius.circular(28),
    ),
    child: child,
  );
  Widget metric(String title, String value) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: context.small),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: context.strong.copyWith(fontSize: 24, letterSpacing: -.5),
          ),
        ),
      ],
    ),
  );
  Widget plot(List<RecordRow> rows, DateTime start, DateTime now) {
    final hourly =
        period.kind == 1 ||
        period.kind == -1 ||
        DateUtils.isSameDay(start, now);
    final rolling = period.kind == -1;
    int offset(DateTime t) => DateTime.utc(
      t.year,
      t.month,
      t.day,
    ).difference(DateTime.utc(start.year, start.month, start.day)).inDays;
    final span = hourly ? 24 : offset(now) + 1;
    final width = (span / 30).ceil().clamp(1, span);
    final n = (span / width).ceil();
    final buckets = List<int>.filled(n, 0), counts = List<int>.filled(n, 0);
    for (final r in rows) {
      final i =
          (rolling
              ? r.time.difference(start).inHours.clamp(0, 23)
              : hourly
              ? r.time.hour
              : offset(r.time)) ~/
          width;
      if (i >= 0 && i < n) {
        buckets[i] += r.total ?? 0;
        counts[i]++;
      }
    }
    final peak = buckets.fold<int>(0, math.max);
    String label(int i) {
      if (rolling) return stamp(start.add(Duration(hours: i))).substring(11);
      if (hourly) return '${i.toString().padLeft(2, '0')}:00';
      final d = DateTime(start.year, start.month, start.day + i * width);
      return '${d.month}/${d.day}';
    }

    final pick = selected != null && selected! < n ? selected : null;
    final cyan = context.chart;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 10,
          children: [
            Text(
              hourly
                  ? 'Tokens · 按小时'
                  : width == 1
                  ? 'Tokens · 按天'
                  : 'Tokens · 每 $width 天',
              style: context.strong,
            ),
            Text('峰值 ${compact(peak)}', style: context.small),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 110,
          child: Stack(
            children: [
              for (final y in [0.0, .5, 1.0])
                Align(
                  alignment: Alignment(0, 2 * y - 1),
                  child: Divider(height: 1, color: context.line),
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (int i = 0; i < n; i++)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () =>
                            setState(() => selected = pick == i ? null : i),
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 1.5),
                            height: buckets[i] == 0
                                ? 3
                                : math.max(5, 105 * buckets[i] / peak),
                            decoration: BoxDecoration(
                              color: pick == i
                                  ? context.ink
                                  : buckets[i] == 0
                                  ? context.line
                                  : cyan,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (rows.isEmpty)
                Center(child: Text('暂无请求', style: context.small)),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final i in {0, n ~/ 3, 2 * n ~/ 3, n - 1})
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label(i),
                    style: context.small.copyWith(fontSize: 12),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          pick == null
              ? '点击柱形查看时段明细'
              : '${label(pick)} 起  ·  ${counts[pick]} 次请求  ·  ${digits(buckets[pick])} Tokens',
          style: context.small,
        ),
      ],
    );
  }

  Future<void> clear() async {
    if (!await confirm(
      context,
      '清空全部用量？',
      '将删除所有时段的本机用量记录并重置已用预算，聊天历史不受影响。',
      '清空',
    )) {
      return;
    }
    try {
      await widget.ledger.clear();
      if (mounted) {
        setState(() {
          model = null;
          provider = null;
          state = null;
          code = null;
          selected = null;
        });
      }
    } catch (_) {
      if (mounted) toast(context, '清空失败');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.ledger,
    builder: (context, _) => _buildStats(context),
  );

  Widget _buildStats(BuildContext context) {
    final ledger = widget.ledger;
    final all = ledger.rows;
    final now = DateTime.now();
    final first = all.fold<DateTime>(
      now,
      (date, row) => row.time.isBefore(date) ? row.time : date,
    );
    final (start, end) = period.bounds(now, first);
    final rows = all
        .where(
          (r) =>
              !r.time.isBefore(start) &&
              !r.time.isAfter(end) &&
              (provider == null || r.provider == provider) &&
              (model == null || r.model == model) &&
              (code == null || r.data['status']?.toString() == code) &&
              (state == null || state == r.state),
        )
        .toList();
    final t = Totals(rows);
    final groups = <String, List<RecordRow>>{};
    if (tab != 0) {
      for (final r in rows) {
        (groups[tab == 1 ? r.provider : r.model] ??= []).add(r);
      }
    }
    final keys = groups.keys.toList()
      ..sort((a, b) => groups[b]!.length.compareTo(groups[a]!.length));
    return Scaffold(
      appBar: AppBar(
        title: const Text('用量统计'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Material(
              color: context.card,
              borderRadius: BorderRadius.circular(24),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '复制筛选结果',
                    icon: const ActionIcon(ActionGlyph.copy, size: 22),
                    onPressed: rows.isEmpty
                        ? null
                        : () async {
                            try {
                              await Clipboard.setData(
                                ClipboardData(text: usageTable(rows)),
                              );
                              if (context.mounted) {
                                toast(
                                  context,
                                  '已复制 ${rows.length} 条用量明细，可粘贴到表格',
                                );
                              }
                            } catch (_) {
                              if (context.mounted) toast(context, '复制失败');
                            }
                          },
                  ),
                  Builder(
                    builder: (anchor) => IconButton(
                      tooltip: '更多操作',
                      onPressed: () async {
                        final action = await popover<String>(
                          anchor,
                          Builder(
                            builder: (ctx) => MenuList([
                              MenuRow(
                                '统计说明',
                                () => Navigator.pop(ctx, 'help'),
                                icon: const ActionIcon(ActionGlyph.info),
                              ),
                              MenuRow(
                                '清空全部用量',
                                (all.isEmpty && ledger.damagedRows == 0) ||
                                        ledger.loading ||
                                        all.any((row) => row.state == '进行中')
                                    ? null
                                    : () => Navigator.pop(ctx, 'clear'),
                                icon: const ActionIcon(ActionGlyph.trash),
                                tint: Theme.of(ctx).colorScheme.error,
                              ),
                            ]),
                          ),
                        );
                        if (!context.mounted) return;
                        if (action == 'clear') {
                          await clear();
                        } else if (action == 'help') {
                          await panel<void>(
                            context,
                            const SingleChildScrollView(
                              padding: EdgeInsets.fromLTRB(24, 0, 24, 24),
                              child: Text(
                                '统计包含连接测试、手动重试和工具回传。每次请求分别记录。\n\n命中率按已返回缓存数据的请求汇总。缺失数据以「—」标记，不计入对应合计。\n\n成本优先采用供应商实报，缺少费用的旧记录按原单价或补估时的参考单价估算。未报告缓存命中量时，按未命中估算。分项与总额可能因阶梯价、折扣或舍入有差异。',
                                style: TextStyle(height: 1.65),
                              ),
                            ),
                          );
                        }
                      },
                      icon: const ActionIcon(ActionGlyph.more, size: 22),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
              itemCount: 1 + math.max(1, tab == 0 ? rows.length : keys.length),
              itemBuilder: (_, index) {
                if (index == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (ledger.loading)
                        const LinearProgressIndicator(semanticsLabel: '正在加载用量'),
                      if (ledger.loadFailed)
                        ListTile(
                          title: const Text('部分用量未能读取'),
                          trailing: TextButton(
                            onPressed: ledger.loading ? null : ledger.load,
                            child: const Text('重试'),
                          ),
                        ),
                      if (ledger.damagedRows > 0)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            '已跳过 ${ledger.damagedRows} 条损坏记录，统计和预算可能不完整。',
                            style: context.small,
                          ),
                        ),
                      toolbar(first, all),
                      if (state != null || code != null)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: () => setState(() {
                              state = null;
                              code = null;
                              selected = null;
                            }),
                            icon: const Icon(Icons.close_rounded, size: 16),
                            label: Text(
                              [
                                ?state,
                                if (code != null) 'HTTP $code',
                              ].join(' · '),
                            ),
                          ),
                        ),
                      if (period.kind == -2)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            '${stamp(start)} — ${period.live ? '现在' : stamp(end)}',
                            style: context.small,
                          ),
                        ),
                      const SizedBox(height: 14),
                      block(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                metric('总请求数', digits(t.count)),
                                metric(
                                  '消耗 Tokens',
                                  t.known == 0 ? '—' : digits(t.tokens),
                                ),
                                metric('缓存命中率', t.ratio),
                              ],
                            ),
                            Divider(height: 28, color: context.line),
                            CostLines(t.breakdown),
                            const SizedBox(height: 6),
                            Text(t.costSources, style: context.small),
                            Divider(height: 28, color: context.line),
                            plot(rows, start, end),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '用量记录 ${t.known}/${t.count}  ·  已计价 ${t.priced}/${t.count}',
                        style: context.small,
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          for (final (idx, title) in [
                            '请求日志',
                            '供应商',
                            '模型',
                          ].indexed)
                            Expanded(
                              child: TextButton(
                                onPressed: () => setState(() => tab = idx),
                                style: TextButton.styleFrom(
                                  backgroundColor: tab == idx
                                      ? context.mist
                                      : null,
                                  foregroundColor: tab == idx
                                      ? context.accent
                                      : context.secondary,
                                ),
                                child: Text(title),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],
                  );
                }
                if (rows.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.all(22),
                    child: Center(child: Text('暂无匹配记录', style: context.small)),
                  );
                }
                if (tab != 0) {
                  final k = keys[index - 1], v = Totals(groups[k]!);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: block(
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(k, style: context.strong),
                          const SizedBox(height: 6),
                          Text(
                            '${v.count} 次  ·  ${v.known == 0 ? '—' : digits(v.tokens)} Tokens',
                            style: context.small,
                          ),
                          Text(
                            '输入 ${v.inputSummary}   输出 ${v.outputSummary}   命中率 ${v.ratio}',
                            style: context.small,
                          ),
                          const SizedBox(height: 10),
                          CostLines(v.breakdown),
                        ],
                      ),
                    ),
                  );
                }
                final r = rows[index - 1];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Group([
                    ListTile(
                      onTap: () => requestDetails(context, r),
                      title: LayoutBuilder(
                        builder: (ctx, c) {
                          final title = Text(
                            r.model,
                            style: ctx.strong,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          );
                          if (r.cost == null) return title;
                          final amount = Text(
                            '${r.data['billed'] == true ? '' : '≈ '}${money(r.cost!)}',
                            style: ctx.small.copyWith(
                              fontWeight: FontWeight.w600,
                              color: ctx.ink,
                            ),
                          );
                          if (c.maxWidth <
                              MediaQuery.textScalerOf(ctx).scale(230)) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [title, amount],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(child: title),
                              const SizedBox(width: 6),
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: c.maxWidth * .47,
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: amount,
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      subtitle: Text(
                        '${r.time.toString().substring(5, 19)}  ·  ${r.state}  ·  ${digits(r.total)} Tokens${r.cost == null ? '\n${r.costNote}' : ''}${r.data['rateSource']?.toString().startsWith('历史补估') == true ? ' · 补估' : ''}',
                        style: context.small,
                      ),
                      trailing: ActionIcon(
                        ActionGlyph.next,
                        size: 18,
                        color: context.secondary,
                      ),
                    ),
                  ]),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Keep the common states in one short list. HTTP codes replace it in place.
class _StatusMenu extends StatefulWidget {
  final String? state, code;
  final List<int> codes;
  const _StatusMenu(this.state, this.code, this.codes);
  @override
  State<_StatusMenu> createState() => _StatusMenuState();
}

class _StatusMenuState extends State<_StatusMenu> {
  bool codes = false;
  @override
  Widget build(BuildContext context) {
    final state = widget.state, code = widget.code;
    void finish(String? status, String? http) =>
        Navigator.pop(context, (status, http));
    void back() => setState(() => codes = false);
    return PopScope<(String?, String?)>(
      canPop: !codes,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && codes) back();
      },
      child: codes
          ? MenuList([
              MenuRow(
                '状态码',
                back,
                icon: const ActionIcon(ActionGlyph.previous),
              ),
              MenuRow(
                '全部',
                () => finish(state, null),
                icon: const ActionIcon(ActionGlyph.grid),
                checked: code == null,
              ),
              for (final v in widget.codes.map((e) => e.toString()))
                MenuRow(
                  v,
                  () => finish(state, code == v ? null : v),
                  checked: code == v,
                  icon: const ActionIcon(ActionGlyph.hash),
                ),
            ], key: const ValueKey('codes'))
          : MenuList([
              for (final (v, glyph) in const [
                ('成功', ActionGlyph.success),
                ('失败', ActionGlyph.failure),
                ('已停止', ActionGlyph.stopped),
                ('已中断', ActionGlyph.interrupted),
              ])
                MenuRow(
                  v,
                  () => finish(state == v ? null : v, code),
                  checked: state == v,
                  icon: ActionIcon(glyph),
                ),
              if (widget.codes.isNotEmpty)
                MenuRow(
                  code == null ? '状态码' : 'HTTP $code',
                  () => setState(() => codes = true),
                  checked: code != null,
                  icon: const ActionIcon(ActionGlyph.hash),
                  branch: true,
                ),
              if (state != null || code != null)
                MenuRow(
                  '清除筛选',
                  () => finish(null, null),
                  icon: const ActionIcon(ActionGlyph.reset),
                  tint: context.accent,
                ),
            ], key: const ValueKey('states')),
    );
  }
}
