bool validCacheCounts(int? input, int? hit, int? write, int? fresh) {
  if ((hit ?? 0) < 0 || (write ?? 0) < 0 || (fresh ?? 0) < 0) return false;
  if (input == null) return true;
  final left = input - (write ?? 0);
  if (left < 0 || (hit ?? 0) > left || (fresh ?? 0) > left) return false;
  return hit == null || fresh == null || fresh == left - hit;
}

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

  void add(CostBreakdown row) {
    if (row.input case final value?) input = (input ?? 0) + value;
    if (row.cache case final value?) cache = (cache ?? 0) + value;
    if (row.output case final value?) output = (output ?? 0) + value;
    if (row.total case final value?) total = (total ?? 0) + value;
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
  final double? input, cache, output;
  const ReferenceCharges._(
    this.written,
    this.fresh,
    this.hit,
    this.input,
    this.cache,
    this.output,
  );

  factory ReferenceCharges({
    required int? inputTokens,
    required int? outputTokens,
    required int? cached,
    required int written,
    required int? uncached,
    required bool conflict,
    required List<num>? rates,
  }) {
    // No hit counter and no independent miss counter: keep cache unknown,
    // while allowing the documented full-input fallback for the estimate.
    final inferred = inputTokens == null || uncached == null
        ? null
        : inputTokens - written - uncached;
    final hit = cached ?? inferred;
    final fresh = inputTokens == null
        ? uncached
        : inputTokens - (hit ?? 0) - written;
    final invalidInput =
        conflict || !validCacheCounts(inputTokens, cached, written, uncached);
    double? amount(num? value) {
      if (value == null || !value.isFinite || value < 0) return null;
      return value / 1000000;
    }

    double? input, cache, output;
    if (rates != null) {
      if (outputTokens != null) {
        output = amount(outputTokens * rates[1].toDouble());
      }
      if (!invalidInput) {
        if (fresh != null) {
          final writeRate = rates.length > 3 ? rates[3] : rates[0];
          input = amount(
            fresh * rates[0].toDouble() + written * writeRate.toDouble(),
          );
        }
        if (hit != null) cache = amount(hit * rates[2].toDouble());
      }
    }
    return ReferenceCharges._(
      written,
      invalidInput ? null : fresh,
      invalidInput ? null : hit,
      input,
      cache,
      output,
    );
  }

  double? get estimate {
    if (input == null || output == null || (hit != null && cache == null)) {
      return null;
    }
    final value = input! + (cache ?? 0) + output!;
    return value.isFinite ? value : null;
  }
}
