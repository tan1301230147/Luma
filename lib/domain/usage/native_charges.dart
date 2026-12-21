import 'dart:ffi';

import '../../native_core.dart';

/// Returned by value. The layout is shared with core/src/charges.rs.
final class NativeCharges extends Struct {
  @Int64()
  external int fresh;
  @Int64()
  external int hit;
  @Int64()
  external int valid;
  @Double()
  external double input;
  @Double()
  external double cache;
  @Double()
  external double output;
  @Double()
  external double estimate;
}

typedef _Calculate =
    NativeCharges Function(
      Int64,
      Int64,
      Int64,
      Int64,
      Int64,
      Uint8,
      Double,
      Double,
      Double,
      Double,
    );
typedef _Call =
    NativeCharges Function(
      int,
      int,
      int,
      int,
      int,
      int,
      double,
      double,
      double,
      double,
    );

final _calculate = openCore().lookupFunction<_Calculate, _Call>(
  'luma_reference_charges_v1',
  isLeaf: true,
);

// Reserve -1 for an absent observation. A negative observation is invalid.
int _count(int? value) => value == null
    ? -1
    : value < 0
    ? -2
    : value;

NativeCharges calculateCharges({
  required int? inputTokens,
  required int? outputTokens,
  required int? cached,
  required int written,
  required int? uncached,
  required bool conflict,
  required List<num>? rates,
}) => _calculate(
  _count(inputTokens),
  _count(outputTokens),
  _count(cached),
  _count(written),
  _count(uncached),
  conflict ? 1 : 0,
  rates?[0].toDouble() ?? double.nan,
  rates?[1].toDouble() ?? double.nan,
  rates?[2].toDouble() ?? double.nan,
  rates != null && rates.length > 3 ? rates[3].toDouble() : double.nan,
);
