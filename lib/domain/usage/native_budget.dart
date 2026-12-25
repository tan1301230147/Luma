import 'dart:ffi';

import '../../native_core.dart';

/// Returned by value. The layout and status codes match core/src/budget.rs.
final class BudgetDecision extends Struct {
  @Int64()
  external int status;
  @Double()
  external double forecast;
}

typedef _Check =
    BudgetDecision Function(
      Int64,
      Int64,
      Double,
      Double,
      Double,
      Double,
      Double,
      Double,
      Double,
      Double,
    );
typedef _Call =
    BudgetDecision Function(
      int,
      int,
      double,
      double,
      double,
      double,
      double,
      double,
      double,
      double,
    );

final _check = openCore().lookupFunction<_Check, _Call>(
  'luma_cost_budget_v1',
  isLeaf: true,
);

// Only a missing limit may disable a scope. Reject explicit NaN as invalid.
double _limit(double? limit) => limit == null
    ? double.nan
    : limit.isNaN
    ? double.infinity
    : limit;

BudgetDecision checkCostBudget({
  required int inputTokens,
  required int outputTokens,
  required List<num> rates,
  required double? turnLimit,
  required double turnSpent,
  required double? sessionLimit,
  required double sessionSpent,
}) => _check(
  inputTokens,
  outputTokens,
  rates[0].toDouble(),
  rates[1].toDouble(),
  rates[2].toDouble(),
  rates.length > 3 ? rates[3].toDouble() : double.nan,
  _limit(turnLimit),
  turnSpent,
  _limit(sessionLimit),
  sessionSpent,
);
