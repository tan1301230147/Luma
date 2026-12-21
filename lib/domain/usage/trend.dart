import 'period.dart';
import 'record.dart';
import 'totals.dart';

/// Only populated intervals allocate storage, even for years of history.
class UsageTrend {
  final PeriodScale scale;
  final rows = <RecordRow>[];
  late final totals = Totals(rows);
  final _groups = <int, List<RecordRow>>{};
  final _totals = <int, Totals>{};

  UsageTrend(this.scale, Iterable<RecordRow> filtered) {
    for (final row in filtered) {
      final time = row.time;
      if (time.isBefore(scale.start) || time.isAfter(scale.end)) continue;
      rows.add(row);
      (_groups[scale.indexOf(time)] ??= []).add(row);
    }
  }

  List<RecordRow> records(int index) => _groups[index] ?? const [];
  Totals at(int index) => _totals[index] ??= Totals(records(index));
}
