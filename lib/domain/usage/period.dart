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
    final end = (live || until == null ? now : until!).toLocal();
    first = first.toLocal();
    final start = switch (kind) {
      -2 => from!.toLocal(),
      -1 => end.subtract(const Duration(hours: 24)),
      0 => DateTime(first.year, first.month, first.day),
      _ => DateTime(end.year, end.month, end.day - kind + 1),
    };
    return (start, end);
  }

  String get label => periods[kind] ?? '自定义';
}

/// Local calendar days, or actual elapsed hours starting at a local hour.
/// The trailing 24-hour window can touch 25 different clock hours.
class PeriodScale {
  final DateTime start, end;
  final bool hourly;
  late final DateTime first;
  late final int length;

  PeriodScale(Period period, DateTime now, DateTime earliest)
    : this._(period.kind, period.bounds(now, earliest));

  PeriodScale._(int kind, (DateTime, DateTime) bounds)
    : start = bounds.$1,
      end = bounds.$2,
      hourly = kind == 1 || kind == -1 {
    // Subtracting the fraction preserves the offset during a repeated hour.
    first = hourly
        ? start.subtract(
            Duration(
              minutes: start.minute,
              seconds: start.second,
              milliseconds: start.millisecond,
              microseconds: start.microsecond,
            ),
          )
        : DateTime(start.year, start.month, start.day);
    if (kind == 1) {
      final tomorrow = DateTime(start.year, start.month, start.day + 1);
      length = (tomorrow.difference(first).inMinutes / 60).ceil();
    } else {
      length = indexOf(end) + 1;
    }
  }

  int indexOf(DateTime time) {
    if (hourly) return time.difference(first).inHours;
    DateTime date(DateTime t) => DateTime.utc(t.year, t.month, t.day);
    return date(time.toLocal()).difference(date(first)).inDays;
  }

  DateTime at(int index) => hourly
      ? first.add(Duration(hours: index))
      : DateTime(first.year, first.month, first.day + index);
}
