import 'dart:math' as math;

import '../../data.dart';
import 'record.dart';
import 'totals.dart';

class BudgetExceeded implements Exception {
  final String message;
  const BudgetExceeded(this.message);
  @override
  String toString() => message;
}

class CostBudget {
  final double? turn, session;
  const CostBudget({this.turn, this.session});
  bool get enabled => turn != null || session != null;
  Json toJson() => {'turn': turn, 'session': session};

  factory CostBudget.read(Object? raw) {
    if (raw == null) return const CostBudget();
    if (raw is! Json ||
        !raw.containsKey('turn') ||
        !raw.containsKey('session')) {
      throw const FormatException();
    }
    double? amount(Object? value) {
      if (value == null) return null;
      if (value is! num || !value.isFinite || value <= 0) {
        throw const FormatException();
      }
      return value.toDouble();
    }

    return CostBudget(
      turn: amount(raw['turn']),
      session: amount(raw['session']),
    );
  }

  /// The forecast is only a guard. Never use it as an observed charge.
  void check(
    Gateway gateway,
    Iterable<RecordRow> history, {
    required String? sessionId,
    required String? turnId,
    required bool test,
    required bool externalTool,
    required List<Json>? messages,
  }) {
    if (!enabled) return;
    if (externalTool) {
      throw const BudgetExceeded('外部工具费用未知，预算保护已暂停调用。请关闭该工具或调整费用预算。');
    }
    final quote = RateSnapshot.forGateway(gateway);
    final rates = quote.rates;
    if (rates == null) {
      throw const BudgetExceeded('模型单价未知，预算保护已暂停请求。请补充模型价格或调整费用预算。');
    }
    // Some protocols include system instructions in the payload directly.
    final input = messages == null
        ? gateway.inputBudget
        : estimateMessageTokens(messages) +
              (test || messages.any((m) => m['role'] == 'system')
                  ? 0
                  : estimateTokens(gateway.instructions));
    final maxInputRate = [rates[0], ...rates.skip(2)].reduce(math.max);
    final forecast =
        (input * maxInputRate + gateway.outputBudget * rates[1]) / 1000000;

    void checkScope(String label, double? limit, Iterable<RecordRow> rows) {
      if (limit == null) return;
      final spent = Totals(rows);
      if (spent.count > spent.priced) {
        throw BudgetExceeded('$label有未计价请求，已暂停调用。请检查用量统计或调整费用预算。');
      }
      if (spent.amount >= limit || spent.amount + forecast > limit) {
        throw BudgetExceeded(
          '$label预算不足（上限 ${money(limit)}，已用 ${money(spent.amount)}，本次预估 ${money(forecast)}）。请降低输出上限或调整费用预算。',
        );
      }
    }

    // A connection test has no conversation. Check the single request against
    // active caps without attributing it to an unrelated session.
    if (!test &&
        ((turn != null && (turnId == null || turnId.isEmpty)) ||
            (session != null && (sessionId == null || sessionId.isEmpty)))) {
      throw const BudgetExceeded('缺少会话或轮次标识，无法核对预算。请重新打开对话。');
    }
    final matching = test
        ? const <RecordRow>[]
        : history.where(
            (r) => r.sessionId == sessionId && r.data['test'] != true,
          );
    checkScope('本轮', turn, matching.where((r) => r.turnId == turnId));
    checkScope('本次会话', session, matching);
  }
}
