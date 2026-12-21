import 'dart:ffi';

import 'package:ffi/ffi.dart';

import '../../native_core.dart';

final class ContextPlan extends Struct {
  @Int64()
  external int keep;
  @Int64()
  external int excerpts;
  @Int64()
  external int share;
  @Int64()
  external int notice;
}

typedef _Plan =
    ContextPlan Function(
      Pointer<Int64>,
      UintPtr,
      Int64,
      Int64,
      Int64,
      Int64,
      Int64,
    );
typedef _DartPlan =
    ContextPlan Function(Pointer<Int64>, int, int, int, int, int, int);
final _plan = openCore().lookupFunction<_Plan, _DartPlan>(
  'luma_context_plan_v1',
  isLeaf: true,
);

ContextPlan selectContext(
  List<int> costs, {
  required int maxTurns,
  required int window,
  required int current,
  required int reserved,
  required int summary,
}) {
  final Pointer<Int64> values = costs.isEmpty
      ? nullptr
      : malloc<Int64>(costs.length);
  try {
    if (costs.isNotEmpty) values.asTypedList(costs.length).setAll(0, costs);
    final plan = _plan(
      values,
      costs.length,
      maxTurns,
      window,
      current,
      reserved,
      summary,
    );
    if (plan.notice < 0 ||
        plan.notice > 3 ||
        plan.keep < 0 ||
        plan.excerpts < 0 ||
        plan.keep > costs.length - plan.excerpts) {
      throw StateError('上下文规划失败');
    }
    return plan;
  } finally {
    if (values != nullptr) malloc.free(values);
  }
}
