import '../../data.dart';
import 'native_budget.dart';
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
    UsagePricing? pricing,
  }) {
    if (!enabled) return;
    if (externalTool) {
      throw const BudgetExceeded('外部工具费用未知，预算保护已暂停调用。请关闭该工具或调整费用预算。');
    }
    final rates = (pricing ?? UsagePricing.forGateway(gateway)).ratesFor(
      gateway.model,
    );
    if (rates == null) {
      throw const BudgetExceeded('模型单价未知，预算保护已暂停请求。请补充模型价格或调整费用预算。');
    }
    // A connection test has no conversation. Check the single request against
    // active caps without attributing it to an unrelated session.
    if (!test &&
        ((turn != null && (turnId == null || turnId.isEmpty)) ||
            (session != null && (sessionId == null || sessionId.isEmpty)))) {
      throw const BudgetExceeded('缺少会话或轮次标识，无法核对预算。请重新打开对话。');
    }
    var turnSpent = 0.0, sessionSpent = 0.0;
    if (!test) {
      // Accumulate in ledger order. A missing cost poisons only its scopes.
      for (final row in history) {
        if (row.sessionId != sessionId || row.data['test'] == true) continue;
        final inTurn = turn != null && row.turnId == turnId;
        if (!inTurn && session == null) continue;
        final cost = row.cost ?? double.nan;
        if (inTurn) turnSpent += cost;
        if (session != null) sessionSpent += cost;
      }
    }

    // Some protocols include system instructions in the payload directly.
    final tokens = gateway.budget;
    final input = messages == null
        ? tokens.input
        : estimateMessageTokens(messages) +
              (test || messages.any((m) => m['role'] == 'system')
                  ? 0
                  : estimateTokens(gateway.instructions));
    final decision = checkCostBudget(
      inputTokens: input,
      outputTokens: tokens.output,
      rates: rates,
      turnLimit: turn,
      turnSpent: turnSpent,
      sessionLimit: session,
      sessionSpent: sessionSpent,
    );
    if (decision.status == 0) return;
    final (label, limit, spent) = switch (decision.status) {
      1 || 2 => ('本轮', turn!, turnSpent),
      3 || 4 => ('本次会话', session!, sessionSpent),
      _ => throw const BudgetExceeded('无法核对请求预算，已暂停调用。请检查输入长度、单价和费用预算。'),
    };
    if (decision.status == 1 || decision.status == 3) {
      throw BudgetExceeded('$label有未计价请求，已暂停调用。请检查用量统计或调整费用预算。');
    }
    throw BudgetExceeded(
      '$label预算不足（上限 ${money(limit)}，已用 ${money(spent)}，本次预留 ${money(decision.forecast)}）。请降低输出上限或调整费用预算。',
    );
  }
}
