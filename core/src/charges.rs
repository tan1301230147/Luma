const UNKNOWN: i64 = -1;

/// Counts use -1 for missing observations. Amounts are USD or NaN.
#[repr(C)]
pub struct ReferenceCharges {
    fresh: i64,
    hit: i64,
    valid: i64,
    input: f64,
    cache: f64,
    output: f64,
    estimate: f64,
}

/// Split the inclusive input by subtraction to avoid overflowing i64 sums.
fn split_input(total: i64, hit: i64, written: i64, fresh: i64) -> Option<(i64, i64)> {
    if total < UNKNOWN || hit < UNKNOWN || written < 0 || fresh < UNKNOWN {
        return None;
    }
    if total == UNKNOWN {
        return Some((fresh, hit));
    }
    let left = total - written;
    if left < 0 || hit > left || fresh > left {
        return None;
    }
    if hit == UNKNOWN {
        // Without an independent miss count, charge the remainder as fresh
        // while keeping the hit observation unknown.
        return Some(if fresh == UNKNOWN {
            (left, UNKNOWN)
        } else {
            (fresh, left - fresh)
        });
    }
    let expected = left - hit;
    (fresh == UNKNOWN || fresh == expected).then_some((expected, hit))
}

fn priced(tokens: i64, rate: f64) -> f64 {
    if tokens < 0 || rate < 0.0 {
        return f64::NAN;
    }
    tokens as f64 * rate
}

fn amount(value: f64) -> f64 {
    if value.is_finite() {
        value / 1_000_000.0
    } else {
        f64::NAN
    }
}

/// Per-request reference amounts at USD per million tokens. A missing write
/// rate (NaN) inherits the ordinary input rate. A bill is applied by Dart.
#[no_mangle]
pub extern "C" fn luma_reference_charges_v1(
    input_tokens: i64,
    output_tokens: i64,
    cached: i64,
    written: i64,
    uncached: i64,
    conflict: u8,
    input_rate: f64,
    output_rate: f64,
    cache_rate: f64,
    write_rate: f64,
) -> ReferenceCharges {
    let written = if written == UNKNOWN { 0 } else { written };
    let counts = split_input(input_tokens, cached, written, uncached).filter(|_| conflict == 0);
    let (fresh, hit) = counts.unwrap_or((UNKNOWN, UNKNOWN));
    let write_rate = if write_rate.is_nan() {
        input_rate
    } else {
        write_rate
    };
    let input = amount(priced(fresh, input_rate) + priced(written, write_rate));
    let cache = amount(priced(hit, cache_rate));
    let output = amount(priced(output_tokens, output_rate));
    let estimate = input + (if hit == UNKNOWN { 0.0 } else { cache }) + output;
    ReferenceCharges {
        fresh,
        hit,
        valid: i64::from(counts.is_some()),
        input,
        cache,
        output,
        estimate,
    }
}

#[cfg(test)]
mod tests {
    use super::luma_reference_charges_v1 as charges;

    #[test]
    fn writes_are_charged_once_at_the_snapshot_rate() {
        for (hit, fresh, rate, input, total) in [
            (800, -1, 15.0, 0.0025, 0.0081),
            (-1, 100, f64::NAN, 0.002, 0.0076),
            (800, 100, 0.0, 0.001, 0.0066),
        ] {
            let c = charges(1000, 200, hit, 100, fresh, 0, 10., 20., 2., rate);
            assert_eq!((c.valid, c.fresh, c.hit), (1, 100, 800));
            assert_eq!((c.input, c.cache, c.output), (input, 0.0016, 0.004));
            assert!((c.estimate - total).abs() < 1e-15);
        }
    }

    #[test]
    fn missing_hits_allow_an_estimate_without_reporting_a_zero() {
        let c = charges(94, 157, -1, -1, -1, 0, 8., 40., f64::NAN, f64::NAN);
        assert_eq!((c.valid, c.fresh, c.hit), (1, 94, -1));
        assert!(c.cache.is_nan());
        assert!((c.estimate - 0.007032).abs() < 1e-15);

        let c = charges(0, 0, 0, -1, -1, 0, 8., 40., 2., f64::NAN);
        assert_eq!((c.valid, c.fresh, c.hit), (1, 0, 0));
        assert_eq!((c.input, c.cache, c.output, c.estimate), (0., 0., 0., 0.));
    }

    #[test]
    fn partial_observations_survive_missing_totals_or_rates() {
        let c = charges(-1, -1, 800, 100, 100, 0, 10., 20., 2., 15.);
        assert_eq!((c.valid, c.fresh, c.hit), (1, 100, 800));
        assert_eq!((c.input, c.cache), (0.0025, 0.0016));
        assert!(c.output.is_nan() && c.estimate.is_nan());

        let c = charges(
            1000,
            200,
            800,
            100,
            -1,
            0,
            f64::NAN,
            f64::NAN,
            f64::NAN,
            f64::NAN,
        );
        assert_eq!((c.valid, c.fresh, c.hit), (1, 100, 800));
        assert!(c.input.is_nan() && c.cache.is_nan() && c.output.is_nan() && c.estimate.is_nan());
    }

    #[test]
    fn invalid_cache_evidence_preserves_only_the_output_charge() {
        for (input, hit, written, fresh, conflict) in [
            (10, 8, 1, 1, 1),
            (10, 8, 1, 2, 0),
            (10, 8, 3, -1, 0),
            (10, -1, 1, 10, 0),
            (10, -1, 11, -1, 0),
            (i64::MIN, -1, i64::MAX, -1, 0),
            (-1, -2, 0, -1, 0),
            (-1, -1, -2, -1, 0),
            (-1, -1, 0, -2, 0),
            (i64::MAX, i64::MAX, i64::MAX, i64::MAX, 0),
        ] {
            let c = charges(input, 200, hit, written, fresh, conflict, 10., 20., 2., 15.);
            assert_eq!((c.valid, c.fresh, c.hit), (0, -1, -1));
            assert!(c.input.is_nan() && c.cache.is_nan() && c.estimate.is_nan());
            assert_eq!(c.output, 0.004);
        }
    }

    #[test]
    fn invalid_prices_and_overflows_never_create_a_billable_estimate() {
        for rate in [-1., f64::INFINITY, f64::MAX] {
            let c = charges(4, 2, 0, 2, 2, 0, 10., 20., 2., rate);
            assert!(c.input.is_nan() && c.estimate.is_nan());
            let c = charges(4, 2, 2, 0, 2, 0, rate, rate, rate, f64::NAN);
            assert!(
                c.input.is_nan() && c.cache.is_nan() && c.output.is_nan() && c.estimate.is_nan()
            );
        }
        let c = charges(i64::MAX, -2, -1, 0, 0, 0, 1., 0., 1., f64::NAN);
        assert_eq!((c.valid, c.fresh, c.hit), (1, 0, i64::MAX));
        assert!(c.cache.is_finite() && c.output.is_nan() && c.estimate.is_nan());
    }
}
