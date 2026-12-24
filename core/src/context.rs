//! Select a contiguous suffix of successful turns without copying message text.
//! Costs are estimates, never billable usage.
#[derive(Debug, PartialEq, Eq)]
#[repr(C)]
pub struct ContextPlan {
    keep: i64,
    excerpts: i64,
    share: i64,
    notice: i64,
}

const INVALID: ContextPlan = ContextPlan {
    keep: 0,
    excerpts: 0,
    share: 0,
    notice: -1,
};

fn select(
    pairs: &[i64],
    max_turns: i64,
    window: i64,
    current: i64,
    reserved: i64,
    summary: i64,
) -> ContextPlan {
    if current < 0 || reserved < 0 || summary < -1 || pairs.iter().any(|&cost| cost < 0) {
        return INVALID;
    }
    let initial = window.saturating_sub(reserved).saturating_sub(current);
    let mut left = initial;
    let mut keep = 0;
    for &cost in pairs {
        if keep >= max_turns || cost > left {
            break;
        }
        keep += 1;
        left -= cost;
    }
    let mut plan = ContextPlan {
        keep,
        excerpts: 0,
        share: 0,
        notice: 0,
    };
    if keep == pairs.len() as i64 {
        if (left as i128) * 5 <= window as i128 {
            plan.notice = 3;
        }
        return plan;
    }
    plan.notice = 1;
    // For a regular request, reserve space for the excerpt and its separators.
    // A positive explicit budget means the caller has already reserved space.
    let allowance = if summary == -1 {
        let spare = initial.saturating_sub(12).min(512);
        if spare < 64 {
            return plan;
        }
        // A recent full answer larger than the entire excerpt budget
        // cannot be replaced faithfully by its own excerpt.
        let floor = i64::from(plan.keep > 0 && pairs[0] > spare);
        while plan.keep > floor && left < spare + 12 {
            plan.keep -= 1;
            left += pairs[plan.keep as usize];
        }
        if left < 76 {
            return plan;
        }
        spare.min(left - 12)
    } else {
        summary
    };
    // UTF-8 lengths of the heading and each pair of role labels.
    let available = allowance - "此前对话摘录（仅供参考）".len().div_ceil(3) as i64;
    if available >= 12 {
        plan.excerpts = (pairs.len() as i64 - plan.keep).min(4).min(available / 12);
        plan.share = available / plan.excerpts - "\n提问　\n回答　".len().div_ceil(3) as i64;
        plan.notice = 2;
    }
    plan
}

/// # Safety
/// For nonzero count, pairs points to count aligned, readable i64 costs in
/// newest-first order for this call. No references survive the call.
#[no_mangle]
pub unsafe extern "C" fn luma_context_plan_v1(
    pairs: *const i64,
    count: usize,
    max_turns: i64,
    window: i64,
    current: i64,
    reserved: i64,
    summary: i64,
) -> ContextPlan {
    let costs = if count == 0 {
        &[]
    } else {
        if pairs.is_null() || !pairs.is_aligned() || count > isize::MAX as usize / size_of::<i64>()
        {
            return INVALID;
        }
        unsafe { std::slice::from_raw_parts(pairs, count) }
    };
    select(costs, max_turns, window, current, reserved, summary)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stop_at_first_overflow_even_if_older_pair_fits() {
        let plan = select(&[30, 90, 1], 3, 100, 20, 20, -1);
        assert_eq!((plan.keep, plan.notice), (1, 1));
        assert_eq!(select(&[60], 1, 100, 20, 20, 0).keep, 1);
        assert_eq!(select(&[40], 1, 100, 20, 20, 0).notice, 3);
        assert_eq!(select(&[39], 1, 100, 20, 20, 0).notice, 0);
    }

    #[test]
    fn compression_rebalances_whole_pairs_and_bounds_excerpts() {
        let plan = select(&[10, 42, 100, 3, 4, 2], 6, 120, 18, 8, -1);
        assert_eq!(
            (plan.keep, plan.excerpts, plan.share, plan.notice),
            (0, 4, 10, 2)
        );
        let manual = select(&[1, 1], 1, 80, 8, 0, 64);
        assert_eq!((manual.keep, manual.excerpts, manual.share), (1, 1, 45));
    }

    #[test]
    fn excerpt_yields_to_the_latest_large_answer() {
        let p = select(&[7900, 1200], 2, 8192, 120, 64, -1);
        assert_eq!((p.keep, p.excerpts, p.notice), (1, 1, 2));
        assert!(p.share <= 96);
        let full = select(&[8008, 1200], 2, 8192, 120, 64, -1);
        assert_eq!((full.keep, full.notice), (1, 1));
    }

    #[test]
    fn reserve_cannot_wrap_into_a_large_history() {
        assert_eq!(select(&[1], 1, i64::MIN, i64::MAX, 16, -1).keep, 0);
        assert_eq!(select(&[i64::MAX, 1], 2, i64::MAX, 0, 0, 0).keep, 1);
        assert_eq!(select(&[-1], 1, 1, 0, 0, 0), INVALID);
        assert_eq!(select(&[100, -1], 2, 10, 0, 0, 64), INVALID);
        let word = 1_i64;
        let unaligned = std::ptr::addr_of!(word).wrapping_byte_add(1);
        assert_eq!(
            unsafe { luma_context_plan_v1(unaligned, 1, 1, 50, 1, 0, 0) },
            INVALID
        );
        assert_eq!(
            unsafe { luma_context_plan_v1(std::ptr::null(), 1, 1, 50, 1, 0, 0) },
            INVALID
        );
    }
}
