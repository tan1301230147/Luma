const UNKNOWN: i64 = -1;

/// A request's cumulative counts. Only raw events may set raw_total.
#[repr(C)]
#[derive(Debug, PartialEq)]
pub struct Usage {
    input: i64,
    output: i64,
    cache: i64,
    write: i64,
    fresh: i64,
    total: i64,
    raw_total: i64,
    observed: i64,
}

fn changed(old: i64, new: i64) -> bool {
    old != UNKNOWN && new != UNKNOWN && old != new
}

/// Merge one parsed snapshot. Missing fields retain their previous value,
/// except when the first raw snapshot supersedes the SDK's estimates.
#[no_mangle]
pub extern "C" fn luma_usage_merge_v1(
    old_input: i64,
    old_output: i64,
    old_cache: i64,
    old_write: i64,
    old_fresh: i64,
    old_total: i64,
    old_raw_total: i64,
    input: i64,
    output: i64,
    cache: i64,
    write: i64,
    fresh: i64,
    total: i64,
    observed: u8,
    raw: u8,
) -> Usage {
    let raw = raw != 0;
    let observed = observed != 0;
    if (!raw && observed) || (raw && [input, output, cache, write, fresh, total] == [UNKNOWN; 6]) {
        return Usage {
            input: old_input,
            output: old_output,
            cache: old_cache,
            write: old_write,
            fresh: old_fresh,
            total: old_total,
            raw_total: old_raw_total,
            observed: i64::from(observed),
        };
    }

    let merge = |old, new| {
        if new == UNKNOWN && (!raw || observed) {
            old
        } else {
            new
        }
    };
    let raw_total = if !raw {
        UNKNOWN
    } else if total != UNKNOWN
        || !observed
        || changed(old_input, input)
        || changed(old_output, output)
    {
        total
    } else {
        old_raw_total
    };
    let input = merge(old_input, input);
    let output = merge(old_output, output);
    let reported = if raw { raw_total } else { total };
    let total = if reported != UNKNOWN {
        reported
    } else if input != UNKNOWN && output != UNKNOWN {
        input.checked_add(output).unwrap_or(UNKNOWN)
    } else if raw {
        UNKNOWN
    } else {
        old_total
    };
    Usage {
        input,
        output,
        cache: merge(old_cache, cache),
        write: merge(old_write, write),
        fresh: merge(old_fresh, fresh),
        total,
        raw_total,
        observed: i64::from(raw),
    }
}

#[cfg(test)]
mod tests {
    use super::{luma_usage_merge_v1 as merge, Usage, UNKNOWN};

    #[test]
    fn empty_raw_frame_does_not_displace_sdk_counts() {
        let sdk = merge(10, 2, 4, 1, 5, 12, -1, -1, -1, -1, -1, -1, -1, 0, 1);
        assert_eq!(
            (sdk.input, sdk.output, sdk.total, sdk.observed),
            (10, 2, 12, 0)
        );
        let raw = merge(10, 2, 4, 1, 5, 12, -1, -1, -1, 0, -1, -1, -1, 0, 1);
        assert_eq!(
            raw,
            Usage {
                input: UNKNOWN,
                output: UNKNOWN,
                cache: 0,
                write: UNKNOWN,
                fresh: UNKNOWN,
                total: UNKNOWN,
                raw_total: UNKNOWN,
                observed: 1,
            }
        );
    }

    #[test]
    fn raw_total_is_sticky_until_known_counts_change() {
        let raw = merge(10, -1, 1, 2, 7, 30, 30, 10, 3, -1, -1, -1, -1, 1, 1);
        assert_eq!((raw.total, raw.raw_total), (30, 30));
        let sdk = merge(10, 3, 1, 2, 7, 30, 30, 0, 0, 0, 0, 0, 0, 1, 0);
        assert_eq!(sdk, raw);
        let updated = merge(10, 3, 1, 2, 7, 30, 30, -1, 4, -1, -1, -1, -1, 1, 1);
        assert_eq!((updated.total, updated.raw_total), (14, UNKNOWN));
    }

    #[test]
    fn overflow_never_wraps_or_reuses_a_stale_total() {
        for raw in [0, 1] {
            let u = merge(
                1,
                1,
                -1,
                -1,
                -1,
                2,
                -1,
                i64::MAX,
                1,
                -1,
                -1,
                -1,
                -1,
                raw,
                raw,
            );
            assert_eq!((u.input, u.output, u.total), (i64::MAX, 1, UNKNOWN));
        }
    }
}
