part of 'stats.dart';

enum _Metric {
  cost('总成本'),
  requests('总请求数'),
  tokens('真实消耗 Tokens'),
  cache('缓存命中率');

  final String label;
  const _Metric(this.label);

  num? value(Totals t) => switch (this) {
    cost => t.hasCny ? t.cny.total : t.breakdown.total,
    requests => t.count,
    tokens => t.known == 0 ? null : t.tokens,
    cache => t.eligible == 0 ? null : t.hits / t.eligible,
  };

  String format(Totals t) {
    if (this == cost && t.hasCny) return t.costSummary;
    if (value(t) == null) return '—';
    return switch (this) {
      cost =>
        '${t.reported < t.priced ? '≈ ' : ''}${usd(t.amount)}${t.priced < t.count ? '（部分）' : ''}',
      requests => digits(t.count),
      tokens => '${digits(t.tokens)}${t.known < t.count ? '（部分）' : ''}',
      cache => t.ratio,
    };
  }
}

typedef _ChartView = ({int page, DateTime? date});
const _ChartView _initialChart = (page: 0, date: null);

/// Resolve a selected local interval against the current rolling range.
/// A refresh must never silently select a different hour or a hidden day.
class _ChartRange {
  static const pageSize = 30;
  late final int page, first, last;
  late final int? selected;

  _ChartRange(PeriodScale scale, _ChartView view) {
    page = view.page * pageSize < scale.length ? view.page : 0;
    last = scale.length - page * pageSize - 1;
    first = math.max(0, last - pageSize + 1);
    final date = view.date;
    final index = date == null ? -1 : scale.indexOf(date);
    selected = index >= first && index <= last && scale.at(index) == date
        ? index
        : null;
  }
}

class _StatsChart extends StatefulWidget {
  final UsageTrend trend;
  final _ChartRange range;
  final ValueChanged<_ChartView> onChange;
  const _StatsChart({
    required this.trend,
    required this.range,
    required this.onChange,
  });

  @override
  State<_StatsChart> createState() => _StatsChartState();
}

class _StatsChartState extends State<_StatsChart>
    with AutomaticKeepAliveClientMixin {
  _Metric metric = _Metric.cost;
  _ChartRange get range => widget.range;
  UsageTrend get trend => widget.trend;
  PeriodScale get scale => trend.scale;
  @override
  bool get wantKeepAlive => true;

  String _format(_Metric item, Totals t) {
    if (item != _Metric.cost || !trend.totals.hasCny) return item.format(t);
    final b = t.cny;
    if (b.total == null) return '—';
    return '${b.hasEstimates ? '≈ ' : ''}${yuan(b.total!)}${b.totalCount < b.count ? '（部分）' : ''}';
  }

  Widget _metric(_Metric item) {
    final active = metric == item;
    final radius = BorderRadius.circular(16);
    return Expanded(
      child: Semantics(
        button: true,
        selected: active,
        child: Ink(
          decoration: BoxDecoration(
            color: active ? Color.lerp(context.card, context.mist, .85) : null,
            border: Border.all(
              color: active
                  ? context.accent.withValues(alpha: context.dark ? .65 : .5)
                  : Colors.transparent,
            ),
            borderRadius: radius,
          ),
          child: InkWell(
            borderRadius: radius,
            onTap: () => setState(() => metric = item),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    item == _Metric.cost && trend.totals.mixed
                        ? '已换算成本'
                        : item.label,
                    style: context.small.copyWith(
                      color: active ? context.accent : context.secondary,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 4),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      _format(item, trend.totals),
                      style: context.strong.copyWith(
                        color: active ? context.accent : context.ink,
                        fontSize: 22,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _metrics() => LayoutBuilder(
    builder: (ctx, constraints) {
      final columns =
          constraints.maxWidth >= MediaQuery.textScalerOf(ctx).scale(13) * 44
          ? 4
          : 2;
      return Column(
        children: [
          for (var i = 0; i < _Metric.values.length; i += columns)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final item in _Metric.values.skip(i).take(columns))
                    _metric(item),
                ],
              ),
            ),
        ],
      );
    },
  );

  String _label(int index, {bool full = false}) {
    final date = scale.at(index);
    if (!scale.hourly) {
      return full ? stamp(date).substring(0, 10) : '${date.month}/${date.day}';
    }
    final start = date.isBefore(scale.start) ? scale.start : date;
    if (!full) return stamp(start).substring(11);
    final next = scale.at(index + 1);
    final end = next.isAfter(scale.end) ? scale.end : next;
    return '${stamp(start).substring(5)}–${stamp(end).substring(11)}';
  }

  void _select(DateTime? date) {
    widget.onChange((page: range.page, date: date));
    if (date == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final index = range.selected;
      if (index == null || scale.at(index) != date) return;
      Scrollable.ensureVisible(
        context,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
      );
    });
  }

  // Never compare dollar and yuan amounts on the same axis.
  num? _barValue(Totals t) => metric == _Metric.cost && trend.totals.hasCny
      ? t.cny.total
      : metric.value(t);

  Widget _bar(int i, num peak) {
    final date = scale.at(i);
    if (date.isAfter(scale.end)) return const Spacer();
    final active = range.selected == i;
    final t = trend.at(i);
    final value = _barValue(t);
    return Expanded(
      child: Semantics(
        button: true,
        selected: active,
        label: '${_label(i, full: true)}，${metric.label} ${_format(metric, t)}',
        child: InkWell(
          key: ValueKey(date),
          onTap: () => _select(active ? null : date),
          child: Ink(
            decoration: active
                ? BoxDecoration(
                    color: context.mist,
                    borderRadius: BorderRadius.circular(6),
                  )
                : null,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 32),
                margin: const EdgeInsets.symmetric(horizontal: 1.5),
                width: value == null
                    ? 8
                    : value == 0
                    ? 4
                    : double.infinity,
                height: value == null
                    ? 2
                    : value == 0
                    ? 4
                    : math.max(6, 108 * (value / peak)),
                decoration: BoxDecoration(
                  color: active
                      ? context.accent
                      : t.count == 0
                      ? context.line
                      : value == null
                      ? context.secondary
                      : range.selected == null
                      ? context.chart
                      : Color.lerp(
                          context.card,
                          context.chart,
                          context.dark ? .56 : .72,
                        ),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _plot(int first, int last) {
    num peak = metric == _Metric.cache ? 1 : 0;
    var empty = true;
    for (int i = first; i <= last; i++) {
      final t = trend.at(i);
      if (t.count > 0) empty = false;
      peak = math.max(peak, _barValue(t) ?? 0);
    }
    final span = last - first;
    final ticks = {
      first,
      first + (span / 3).round(),
      first + (span * 2 / 3).round(),
      last,
    };
    return Column(
      children: [
        SizedBox(
          height: 112,
          child: Stack(
            children: [
              for (final y in [-1.0, 0.0, 1.0])
                Align(
                  alignment: Alignment(0, y),
                  child: Divider(height: 1, color: context.line),
                ),
              Row(
                children: [for (int i = first; i <= last; i++) _bar(i, peak)],
              ),
              if (empty)
                IgnorePointer(
                  child: Center(
                    child: ColoredBox(
                      color: context.card,
                      child: Text('暂无请求', style: context.small),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: span == 0
              ? MainAxisAlignment.center
              : MainAxisAlignment.spaceBetween,
          children: [
            for (final i in ticks)
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _label(i),
                    style: context.small.copyWith(fontSize: 12),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _pageButton(bool previous) => IconButton(
    tooltip: previous ? '更早的日期' : '更晚的日期',
    icon: ActionIcon(previous ? ActionGlyph.previous : ActionGlyph.next),
    onPressed: (previous ? range.first == 0 : range.page == 0)
        ? null
        : () => widget.onChange((
            page: range.page + (previous ? 1 : -1),
            date: null,
          )),
  );

  Widget _selection(int index, int first, int last) {
    final title = _label(index, full: true);
    final value = '${metric.label} ${_format(metric, trend.at(index))}';
    return Semantics(
      liveRegion: true,
      child: Row(
        children: [
          IconButton(
            tooltip: '上一时段',
            onPressed: index > first
                ? () => _select(scale.at(index - 1))
                : null,
            icon: const ActionIcon(ActionGlyph.previous),
          ),
          Expanded(
            child: prism.Tooltip(
              message: '取消时段筛选',
              child: InkWell(
                onTap: () => _select(null),
                borderRadius: BorderRadius.circular(16),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              style: context.small,
                              textAlign: TextAlign.center,
                            ),
                            Text(
                              value,
                              style: context.strong,
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      ActionIcon(
                        ActionGlyph.close,
                        size: 16,
                        color: context.secondary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: '下一时段',
            onPressed: index < last && !scale.at(index + 1).isAfter(scale.end)
                ? () => _select(scale.at(index + 1))
                : null,
            icon: const ActionIcon(ActionGlyph.next),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final first = range.first, last = range.last, pick = range.selected;
    final paged = scale.length > _ChartRange.pageSize;
    return Material(
      color: context.card,
      borderRadius: BorderRadius.circular(28),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _metrics(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Row(
                children: [
                  Text(scale.hourly ? '按小时' : '按天', style: context.small),
                  const Spacer(),
                  if (paged) ...[
                    _pageButton(true),
                    Text(
                      '${range.page + 1}/${(scale.length / _ChartRange.pageSize).ceil()}',
                      style: context.small,
                    ),
                    _pageButton(false),
                  ],
                ],
              ),
            ),
            if (metric == _Metric.cost && trend.totals.mixed)
              Text(
                '另有 ${trend.totals.unconverted.count} 笔请求未换算，未计入人民币成本',
                style: context.small,
              ),
            _plot(first, last),
            if (pick != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _selection(pick, first, last),
              ),
          ],
        ),
      ),
    );
  }
}
