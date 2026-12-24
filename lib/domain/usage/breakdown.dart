import 'native_charges.dart';

/// Reference amounts in USD. Each component is estimated from the request's
/// own rates. Only [total] may be a supplier bill, even if that bill is zero.
class CostBreakdown {
  double? input, cache, output, total;
  int count = 0,
      inputCount = 0,
      cacheCount = 0,
      outputCount = 0,
      totalCount = 0;
  bool hasWrites = false, hasReported = false, hasEstimates = false;

  bool get partial =>
      count != totalCount ||
      count != inputCount ||
      count != cacheCount ||
      count != outputCount;

  CostBreakdown();

  CostBreakdown.request({
    required ReferenceCharges charges,
    required this.total,
    required bool billed,
  }) {
    input = charges.input;
    cache = charges.cache;
    output = charges.output;
    hasWrites = charges.written > 0;
    count = 1;
    inputCount = input == null ? 0 : 1;
    cacheCount = cache == null ? 0 : 1;
    outputCount = output == null ? 0 : 1;
    totalCount = total == null ? 0 : 1;
    hasReported = total != null && billed;
    hasEstimates = total != null && !billed;
  }

  void add(CostBreakdown row, {double multiplier = 1}) {
    if (row.input case final value?) input = (input ?? 0) + value * multiplier;
    if (row.cache case final value?) cache = (cache ?? 0) + value * multiplier;
    if (row.output case final value?) {
      output = (output ?? 0) + value * multiplier;
    }
    if (row.total case final value?) total = (total ?? 0) + value * multiplier;
    count += row.count;
    inputCount += row.inputCount;
    cacheCount += row.cacheCount;
    outputCount += row.outputCount;
    totalCount += row.totalCount;
    hasWrites |= row.hasWrites;
    hasReported |= row.hasReported;
    hasEstimates |= row.hasEstimates;
  }
}

/// An inclusive input counter contains three disjoint token groups. Writes
/// use their own rate but are grouped with uncached input for display.
class ReferenceCharges {
  final int written;
  final int? fresh, hit;
  final double? input, cache, output, estimate;
  final bool valid;

  ReferenceCharges._(this.written, NativeCharges charges)
    : fresh = charges.fresh < 0 ? null : charges.fresh,
      hit = charges.hit < 0 ? null : charges.hit,
      input = charges.input.isFinite ? charges.input : null,
      cache = charges.cache.isFinite ? charges.cache : null,
      output = charges.output.isFinite ? charges.output : null,
      estimate = charges.estimate.isFinite ? charges.estimate : null,
      valid = charges.valid == 1;

  factory ReferenceCharges({
    required int? inputTokens,
    required int? outputTokens,
    required int? cached,
    required int written,
    required int? uncached,
    required bool conflict,
    required List<num>? rates,
  }) => ReferenceCharges._(
    written,
    calculateCharges(
      inputTokens: inputTokens,
      outputTokens: outputTokens,
      cached: cached,
      written: written,
      uncached: uncached,
      conflict: conflict,
      rates: rates,
    ),
  );
}
