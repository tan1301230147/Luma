import 'package:prism_ui/prism_ui.dart' as prism;
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../luma_icons.dart';
import '../../domain/usage/trend.dart';
import '../../meter.dart';
import '../../popover.dart';
import '../../style.dart';
import 'cost_lines.dart';
import 'details.dart';
import 'period.dart';

part 'stats_chart.dart';

class Stats extends StatefulWidget {
  final Ledger ledger;
  const Stats(this.ledger, {super.key});
  @override
  State<Stats> createState() => _StatsState();
}

class _StatsState extends State<Stats> {
  Period period = const Period();
  int tab = 0;
  final chart = ValueNotifier<_ChartView>(_initialChart);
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
    chart.dispose();
    super.dispose();
  }

  void changeFilters(VoidCallback change) {
    chart.value = _initialChart;
    setState(change);
  }

  String? provider, model, state, code;
  static const filterText = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w500,
  );
  Widget trigger(
    String label,
    String value,
    Future<void> Function(BuildContext) open, {
    bool active = false,
    IconData? leading,
    bool iconOnly = false,
  }) {
    final color = active ? context.accent : context.ink;
    return Builder(
      builder: (anchor) => Semantics(
        button: true,
        label: iconOnly || value != label ? label : null,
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
                  Icon(leading, size: iconOnly ? 20 : 18, color: color),
                if (!iconOnly) ...[
                  if (leading != null) const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      value,
                      maxLines: leading == null ? 1 : 3,
                      overflow: TextOverflow.ellipsis,
                      style: filterText.copyWith(color: color),
                    ),
                  ),
                  if (leading == null)
                    Icon(LumaIcons.down, size: 16, color: context.secondary),
                ],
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
                    ? const Icon(LumaIcons.grid, size: 20)
                    : label == '供应商'
                    ? Brand(v, size: 19)
                    : const Icon(LumaIcons.layers, size: 20),
              ),
          ]),
        ),
        width: label == '模型' ? 244 : 196,
      );
      if (i != null && mounted) {
        changeFilters(() => change(values[i]));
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
          changeFilters(() => period = result);
        }
      },
      active: true,
      leading: LumaIcons.calendar,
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
    final status = [?state, if (code != null) 'HTTP $code'].join(' · ');
    final more = trigger(
      '状态与状态码',
      status,
      (anchor) async {
        final codes =
            all.map((r) => r.data['status']).whereType<int>().toSet().toList()
              ..sort();
        final result = await popover<(String?, String?)>(
          anchor,
          _StatusMenu(state, code, codes),
        );
        if (result != null && mounted) {
          changeFilters(() {
            state = result.$1;
            code = result.$2;
          });
        }
      },
      active: status.isNotEmpty,
      leading: LumaIcons.filter,
      iconOnly: status.isEmpty,
    );
    Widget rule() => Container(color: context.line, width: 1, height: 16);
    return Material(
      color: context.card,
      borderRadius: BorderRadius.circular(20),
      child: LayoutBuilder(
        builder: (ctx, c) {
          // Include the icon, gap and padding in each control's natural width.
          double width(String text, double extra) => math.max(
            48,
            TextPainter.computeWidth(
                  text: TextSpan(
                    text: text,
                    style: DefaultTextStyle.of(ctx).style.merge(filterText),
                  ),
                  textDirection: Directionality.of(ctx),
                  textScaler: MediaQuery.textScalerOf(ctx),
                  maxLines: 1,
                ).ceilToDouble() +
                extra,
          );
          final dateWidth = width(period.label, 32);
          final vendorWidth = width(provider ?? '供应商', 25);
          final modelWidth = width(model ?? '模型', 25);
          final statusWidth = status.isEmpty ? 48.0 : width(status, 32);
          final total = dateWidth + vendorWidth + modelWidth + statusWidth + 3;
          if (total > c.maxWidth) {
            return Column(
              children: [
                Row(
                  children: [
                    Expanded(flex: dateWidth.ceil(), child: date),
                    rule(),
                    if (status.isEmpty)
                      SizedBox(width: 48, child: more)
                    else
                      Expanded(flex: statusWidth.ceil(), child: more),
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
          final spare = (c.maxWidth - total) / 3;
          return Row(
            children: [
              SizedBox(width: dateWidth + spare, child: date),
              rule(),
              SizedBox(width: vendorWidth + spare, child: vendors),
              rule(),
              Expanded(child: models),
              rule(),
              SizedBox(width: statusWidth, child: more),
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

  Future<void> clear() async {
    if (!await confirm(
      context,
      '清空全部用量？',
      '将清除所有会话的调试详情和用量，保留聊天正文及草稿。已清除的用量无法重算。启用预算时，已有会话可能因无法核对费用而暂停请求。',
      '清空',
    )) {
      return;
    }
    try {
      await widget.ledger.clear();
      if (mounted) {
        changeFilters(() {
          model = null;
          provider = null;
          state = null;
          code = null;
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
    final scale = PeriodScale(period, now, first);
    final trend = UsageTrend(
      scale,
      all.where(
        (r) =>
            (provider == null || r.provider == provider) &&
            (model == null || r.model == model) &&
            (code == null || r.data['status']?.toString() == code) &&
            (state == null || state == r.state),
      ),
    );
    // Selecting an interval narrows the list and export, without recomputing
    // the filtered trend or changing its scale and totals.
    return ValueListenableBuilder(
      valueListenable: chart,
      builder: (context, view, _) => _results(first, trend, view),
    );
  }

  Widget _results(DateTime first, UsageTrend trend, _ChartView view) {
    final ledger = widget.ledger;
    final all = ledger.rows;
    final scale = trend.scale;
    final range = _ChartRange(scale, view);
    final rows = range.selected == null
        ? trend.rows
        : trend.records(range.selected!);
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
                    icon: const CopyIcon(),
                    onPressed: rows.isEmpty
                        ? null
                        : () async {
                            try {
                              await Clipboard.setData(
                                ClipboardData(text: usageTable(rows)),
                              );
                              if (mounted) {
                                toast(
                                  context,
                                  '已复制 ${rows.length} 条用量明细，可粘贴到表格',
                                );
                              }
                            } catch (_) {
                              if (mounted) toast(context, '复制失败');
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
                                icon: const Icon(LumaIcons.info, size: 20),
                              ),
                              MenuRow(
                                '清空全部用量',
                                (all.isEmpty && ledger.damagedRows == 0) ||
                                        ledger.loading ||
                                        all.any((row) => row.state == '进行中')
                                    ? null
                                    : () => Navigator.pop(ctx, 'clear'),
                                icon: const Icon(LumaIcons.delete, size: 20),
                                tint: Theme.of(ctx).colorScheme.error,
                              ),
                            ]),
                          ),
                        );
                        if (!mounted) return;
                        if (action == 'clear') {
                          await clear();
                        } else if (action == 'help') {
                          await panel<void>(
                            context,
                            const SingleChildScrollView(
                              padding: EdgeInsets.fromLTRB(24, 0, 24, 24),
                              child: Text(
                                '统计包含标题生成、连接测试、手动重试和工具回传。每次请求分别记录。\n\n真实消耗 Tokens 以供应商实报的总量为准。缺少总量时，只在输入和输出均已返回时相加，不按字数计算。\n\n缓存命中率使用有效请求的缓存命中量之和除以这些请求的输入量之和。缺失或冲突的缓存数据不参与计算。\n\n各项指标分别汇总有效记录。\n\n成本优先采用供应商实报，其余费用按当前模型单价计算。调整单价、汇率或折扣倍率会改变历史费用，分项按对应单价计算。未报告缓存命中量时，按未命中计。分项与总额可能因阶梯价、折扣或舍入有差异。',
                                style: TextStyle(height: 1.65),
                              ),
                            ),
                          );
                        }
                      },
                      icon: const Icon(LumaIcons.more, size: 22),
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
                        LumaRow(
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
                      if (period.kind == -2)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            '${stamp(scale.start)} — ${period.live ? '现在' : stamp(scale.end)}',
                            style: context.small,
                          ),
                        ),
                      const SizedBox(height: 12),
                      _StatsChart(
                        trend: trend,
                        range: range,
                        onChange: (view) => chart.value = view,
                      ),
                      const SizedBox(height: 8),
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
                            [
                              '${v.count} 次',
                              if (v.known > 0)
                                '${_Metric.tokens.format(v)} Tokens',
                            ].join('  ·  '),
                            style: context.small,
                          ),
                          if (v.measuredInputs > 0 ||
                              v.measuredOutputs > 0 ||
                              v.eligible > 0)
                            Text(
                              [
                                if (v.measuredInputs > 0)
                                  '输入 ${v.inputSummary}',
                                if (v.measuredOutputs > 0)
                                  '输出 ${v.outputSummary}',
                                if (v.eligible > 0) '命中率 ${v.ratio}',
                              ].join('   '),
                              style: context.small,
                            ),
                          const SizedBox(height: 10),
                          PaymentLines(v),
                        ],
                      ),
                    ),
                  );
                }
                return _request(context, rows[index - 1]);
              },
            ),
          ),
        ),
      ),
    );
  }
}

Widget _request(BuildContext context, RecordRow r) => Padding(
  padding: const EdgeInsets.only(bottom: 8),
  child: Group([
    LumaRow(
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
            r.paymentCny == null ? money(r.cost!) : yuan(r.paymentCny!),
            style: ctx.small.copyWith(
              fontWeight: FontWeight.w600,
              color: ctx.ink,
            ),
          );
          if (c.maxWidth < MediaQuery.textScalerOf(ctx).scale(230)) {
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
                constraints: BoxConstraints(maxWidth: c.maxWidth * .47),
                child: FittedBox(fit: BoxFit.scaleDown, child: amount),
              ),
            ],
          );
        },
      ),
      subtitle: Text(
        [
          r.time.toString().substring(5, 19),
          r.state,
          if (r.total != null) '${digits(r.total)} Tokens',
        ].join('  ·  '),
        style: context.small,
      ),
      trailing: Icon(LumaIcons.next, size: 18, color: context.secondary),
    ),
  ]),
);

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
                icon: const Icon(LumaIcons.previous, size: 20),
              ),
              MenuRow(
                '全部',
                () => finish(state, null),
                icon: const Icon(LumaIcons.grid, size: 20),
                checked: code == null,
              ),
              for (final v in widget.codes.map((e) => e.toString()))
                MenuRow(
                  v,
                  () => finish(state, code == v ? null : v),
                  checked: code == v,
                  icon: const Icon(LumaIcons.hash, size: 20),
                ),
            ], key: const ValueKey('codes'))
          : MenuList([
              for (final (v, glyph) in const [
                ('成功', LumaIcons.success),
                ('失败', LumaIcons.failure),
                ('已停止', LumaIcons.stop),
                ('已中断', LumaIcons.interrupted),
              ])
                MenuRow(
                  v,
                  () => finish(state == v ? null : v, code),
                  checked: state == v,
                  icon: Icon(glyph, size: 20),
                ),
              if (widget.codes.isNotEmpty)
                MenuRow(
                  code == null ? '状态码' : 'HTTP $code',
                  () => setState(() => codes = true),
                  checked: code != null,
                  icon: const Icon(LumaIcons.hash, size: 20),
                  branch: true,
                ),
              if (state != null || code != null)
                MenuRow(
                  '清除筛选',
                  () => finish(null, null),
                  icon: const Icon(LumaIcons.reset, size: 20),
                  tint: context.accent,
                ),
            ], key: const ValueKey('states')),
    );
  }
}
