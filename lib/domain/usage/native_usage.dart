import 'dart:ffi';

import '../../native_core.dart';

/// Returned by value. The field order matches Usage in core/src/usage.rs.
final class NativeUsage extends Struct {
  @Int64()
  external int input;
  @Int64()
  external int output;
  @Int64()
  external int cache;
  @Int64()
  external int written;
  @Int64()
  external int fresh;
  @Int64()
  external int total;
  @Int64()
  external int rawTotal;
  @Int64()
  external int observed;
}

typedef _Merge =
    NativeUsage Function(
      Int64,
      Int64,
      Int64,
      Int64,
      Int64,
      Int64,
      Int64,
      Int64,
      Int64,
      Int64,
      Int64,
      Int64,
      Int64,
      Uint8,
      Uint8,
    );
typedef _Call =
    NativeUsage Function(
      int,
      int,
      int,
      int,
      int,
      int,
      int,
      int,
      int,
      int,
      int,
      int,
      int,
      int,
      int,
    );

final _merge = openCore().lookupFunction<_Merge, _Call>(
  'luma_usage_merge_v1',
  isLeaf: true,
);

NativeUsage mergeUsage(
  NativeUsage? previous, {
  required bool raw,
  required int? input,
  required int? output,
  required int? cache,
  required int? written,
  required int? fresh,
  required int? total,
}) => _merge(
  previous?.input ?? -1,
  previous?.output ?? -1,
  previous?.cache ?? -1,
  previous?.written ?? -1,
  previous?.fresh ?? -1,
  previous?.total ?? -1,
  previous?.rawTotal ?? -1,
  input ?? -1,
  output ?? -1,
  cache ?? -1,
  written ?? -1,
  fresh ?? -1,
  total ?? -1,
  previous?.observed ?? 0,
  raw ? 1 : 0,
);
