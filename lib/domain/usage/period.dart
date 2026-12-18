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
