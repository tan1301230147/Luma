import 'action_glyph.dart';
import 'popover.dart';
import 'package:material_ui/material_ui.dart';
import 'style.dart';

String stamp(DateTime d) => d.toString().substring(0, 16).replaceAll('-', '/');
const periods = {
  1: '当天',
  -1: '近 24 小时',
  7: '近 7 天',
  14: '近 14 天',
  30: '近 30 天',
  0: '全部',
};

class Period {
  final int kind;
  final DateTime? from, until;
  final bool live;
  const Period([this.kind = 1, this.from, this.until, this.live = true]);
  (DateTime, DateTime) bounds(DateTime now, DateTime first) {
    final end = live || until == null ? now : until!;
    final start = switch (kind) {
      -2 => from!,
      -1 => end.subtract(const Duration(hours: 24)),
      0 => DateTime(first.year, first.month, first.day),
      _ => DateTime(end.year, end.month, end.day - kind + 1),
    };
    return (start, end);
  }

  String get label => periods[kind] ?? '自定义';
}

class PeriodMenu extends StatelessWidget {
  final Period period;
  const PeriodMenu(this.period, {super.key});
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
    child: LayoutBuilder(
      builder: (ctx, c) {
        final columns = c.maxWidth >= MediaQuery.textScalerOf(ctx).scale(260)
            ? 3
            : 2;
        return Column(
          children: [
            for (int i = 0; i < 6; i += columns)
              Row(
                children: [
                  for (final e in periods.entries.skip(i).take(columns))
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 48),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 3,
                              vertical: 7,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            foregroundColor: e.key == period.kind
                                ? ctx.accent
                                : ctx.menuInk,
                            backgroundColor: e.key == period.kind
                                ? ctx.mist
                                : Colors.transparent,
                          ),
                          onPressed: () => Navigator.pop(ctx, e.key),
                          child: Text(
                            e.value,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Divider(
                height: 10,
                color: ctx.menuInk.withValues(alpha: .09),
              ),
            ),
            MenuRow(
              '自定义时间',
              () => Navigator.pop(ctx, -2),
              icon: const ActionIcon(ActionGlyph.calendar),
              branch: true,
              checked: period.kind == -2,
            ),
          ],
        );
      },
    ),
  );
}

class PeriodPicker extends StatefulWidget {
  final Period period;
  final DateTime first;
  const PeriodPicker(this.period, this.first, {super.key});
  @override
  State<PeriodPicker> createState() => _PeriodPickerState();
}

class _PeriodPickerState extends State<PeriodPicker> {
  late Period period = widget.period;
  late final now = DateTime.now();
  late DateTime from = period.bounds(now, widget.first).$1,
      to = period.bounds(now, widget.first).$2,
      month = from;
  late bool follow = period.live;
  bool start = true;
  DateTime get chosen => start ? from : to;
  void change(DateTime d) {
    setState(() {
      period = const Period(-2);
      if (start) {
        from = d;
      } else {
        to = DateTime(d.year, d.month, d.day, d.hour, d.minute, 59, 999, 999);
        follow = false;
      }
      month = d;
    });
  }

  Future<void> clock(bool isStart) async {
    setState(() => start = isStart);
    final value = chosen;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(value),
      helpText: isStart ? '开始时间' : '结束时间',
      cancelText: '取消',
      confirmText: '确定',
      hourLabelText: '时',
      minuteLabelText: '分',
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (time != null && mounted) {
      change(
        DateTime(value.year, value.month, value.day, time.hour, time.minute),
      );
    }
  }

  Widget field(bool first) {
    final d = first ? from : to;
    final active = first == start;
    final tint = active ? context.accent : context.secondary;
    return Material(
      color: active ? context.mist : context.paper,
      borderRadius: BorderRadius.circular(15),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(15),
            onTap: () => setState(() {
              start = first;
              month = d;
            }),
            child: Container(
              width: double.infinity,
              alignment: Alignment.center,
              padding: const EdgeInsets.fromLTRB(4, 7, 4, 0),
              constraints: const BoxConstraints(minHeight: 48),
              child: Column(
                children: [
                  Text(
                    first ? '开始日期' : '结束日期',
                    style: context.small.copyWith(color: tint, fontSize: 12),
                  ),
                  Text(
                    stamp(d).substring(0, 10),
                    style: context.strong.copyWith(fontSize: 14),
                  ),
                ],
              ),
            ),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              minimumSize: const Size(48, 48),
            ),
            onPressed: () => clock(first),
            icon: const Icon(Icons.schedule_rounded, size: 16),
            label: Text(stamp(d).substring(11)),
          ),
        ],
      ),
    );
  }

  Widget calendar() {
    final base = DateTime(month.year, month.month), skip = base.weekday % 7;
    final max = DateTime(month.year, month.month + 1, 0).day;
    final length = ((skip + max) / 7).ceil() * 7;
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: '上个月',
              onPressed: () =>
                  setState(() => month = DateTime(month.year, month.month - 1)),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Expanded(
              child: Text(
                '${month.year} 年 ${month.month} 月',
                style: context.strong,
                textAlign: TextAlign.center,
              ),
            ),
            IconButton(
              tooltip: '下个月',
              onPressed: DateTime(month.year, month.month + 1).isAfter(now)
                  ? null
                  : () => setState(
                      () => month = DateTime(month.year, month.month + 1),
                    ),
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
        LayoutBuilder(
          builder: (ctx, c) {
            final cell =
                MediaQuery.textScalerOf(ctx).scale(16).clamp(24.0, 42.0) + 20;
            return Column(
              children: [
                Row(
                  children: [
                    for (final day in '日一二三四五六'.split(''))
                      Expanded(
                        child: Center(child: Text(day, style: context.small)),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                for (int row = 0; row < length; row += 7)
                  Row(
                    children: [
                      for (int col = 0; col < 7; col++)
                        Expanded(
                          child: SizedBox(
                            height: cell,
                            child: dayTile(row + col - skip + 1, max),
                          ),
                        ),
                    ],
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget dayTile(int n, int max) {
    if (n < 1 || n > max) return const SizedBox.shrink();
    final d = DateTime(month.year, month.month, n);
    final active = DateUtils.isSameDay(chosen, d);
    final endpoint = DateUtils.isSameDay(from, d) || DateUtils.isSameDay(to, d);
    final within = d.isAfter(from) && d.isBefore(to);
    final disabled = d.isAfter(now);
    return Semantics(
      label: stamp(d).substring(0, 10),
      selected: active,
      button: true,
      child: InkWell(
        onTap: disabled
            ? null
            : () => change(
                DateTime(d.year, d.month, d.day, chosen.hour, chosen.minute),
              ),
        child: Center(
          child: Container(
            alignment: Alignment.center,
            margin: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: active
                  ? context.accent
                  : endpoint || within
                  ? context.mist
                  : null,
              borderRadius: BorderRadius.circular(12),
              border: endpoint && !active
                  ? Border.all(color: context.accent)
                  : null,
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '$n',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: endpoint ? FontWeight.w700 : FontWeight.w400,
                  color: disabled
                      ? Theme.of(context).disabledColor
                      : active
                      ? Theme.of(context).colorScheme.onPrimary
                      : context.ink,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final valid =
        !from.isAfter(follow ? now : to) &&
        !from.isAfter(now) &&
        !to.isAfter(
          DateTime(
            now.year,
            now.month,
            now.day,
            now.hour,
            now.minute,
            59,
            999,
            999,
          ),
        );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (_, c) =>
                      c.maxWidth >= MediaQuery.textScalerOf(context).scale(230)
                      ? Row(
                          children: [
                            Expanded(child: field(true)),
                            const SizedBox(width: 8),
                            Expanded(child: field(false)),
                          ],
                        )
                      : Column(
                          children: [
                            field(true),
                            const SizedBox(height: 6),
                            field(false),
                          ],
                        ),
                ),
                calendar(),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('结束时间跟随现在', style: TextStyle(fontSize: 14)),
                  value: follow,
                  onChanged: (v) => setState(() {
                    follow = v!;
                    period = const Period(-2);
                    if (follow) to = now;
                  }),
                ),
                if (!valid)
                  Text(
                    '请检查起止顺序，时间不能晚于当前时刻',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
          child: Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
              ),
              Expanded(
                child: FilledButton(
                  onPressed: valid
                      ? () => Navigator.pop(
                          context,
                          period.kind == -2
                              ? Period(-2, from, to, follow)
                              : period,
                        )
                      : null,
                  child: const Text('确定'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
