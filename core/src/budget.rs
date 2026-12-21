/// Returned by value to native_budget.dart. Only ALLOWED permits a request.
#[repr(C)]
pub struct BudgetDecision {
    status: i64,
    forecast: f64,
}

const ALLOWED: i64 = 0;
const TURN_UNPRICED: i64 = 1;
const TURN_EXCEEDED: i64 = 2;
const SESSION_UNPRICED: i64 = 3;
const SESSION_EXCEEDED: i64 = 4;
const INVALID: i64 = 5;

fn check_scope(limit: f64, spent: f64, forecast: f64, unpriced: i64, exceeded: i64) -> i64 {
    if limit.is_nan() {
        ALLOWED
    } else if spent.is_nan() {
        unpriced
    } else if !limit.is_finite() || limit <= 0.0 || !spent.is_finite() || spent < 0.0 {
        INVALID
    } else if spent >= limit || spent + forecast > limit {
        exceeded
    } else {
        ALLOWED
    }
}

/// Rates are USD per million tokens. A missing write rate inherits input.
/// A NaN limit disables that scope. NaN spent means an unpriced request.
#[no_mangle]
pub extern "C" fn luma_cost_budget_v1(
    input_tokens: i64,
    output_tokens: i64,
    input_rate: f64,
    output_rate: f64,
    cache_rate: f64,
    write_rate: f64,
    turn_limit: f64,
    turn_spent: f64,
    session_limit: f64,
    session_spent: f64,
) -> BudgetDecision {
    let invalid = BudgetDecision {
        status: INVALID,
        forecast: f64::NAN,
    };
    let write_rate = if write_rate.is_nan() {
        input_rate
    } else {
        write_rate
    };
    // The context estimator saturates at i64::MAX on overflow.
    if !(0..i64::MAX).contains(&input_tokens)
        || !(0..i64::MAX).contains(&output_tokens)
        || [input_rate, output_rate, cache_rate, write_rate]
            .iter()
            .any(|rate| !rate.is_finite() || *rate < 0.0)
    {
        return invalid;
    }

    let max_input_rate = input_rate.max(cache_rate).max(write_rate);
    let forecast =
        (input_tokens as f64 * max_input_rate + output_tokens as f64 * output_rate) / 1_000_000.0;
    if !forecast.is_finite() {
        return invalid;
    }

    let mut status = check_scope(
        turn_limit,
        turn_spent,
        forecast,
        TURN_UNPRICED,
        TURN_EXCEEDED,
    );
    if status == ALLOWED {
        status = check_scope(
            session_limit,
            session_spent,
            forecast,
            SESSION_UNPRICED,
            SESSION_EXCEEDED,
        );
    }
    BudgetDecision { status, forecast }
}

#[cfg(test)]
mod tests {
    use super::{luma_cost_budget_v1 as check, *};
    const NAN: f64 = f64::NAN;

    #[test]
    fn forecast_uses_the_highest_possible_input_price() {
        for (read, write, expected) in [
            (1., NAN, 0.000100),
            (10., 0., 0.000130),
            (10., 15., 0.000180),
        ] {
            let result = check(10, 2, 7., 15., read, write, expected, 0., NAN, NAN);
            assert_eq!(result.forecast, expected);
            assert_eq!(result.status, ALLOWED);
        }
    }

    #[test]
    fn exact_forecast_fits_but_an_exhausted_scope_blocks_free_requests() {
        let status = |turn, session, output| {
            check(0, output, 0., 250000., 0., NAN, 1., turn, 2., session).status
        };
        assert_eq!(status(0.75, 1.75, 1), ALLOWED);
        assert_eq!(status(0.75, 1.75, 2), TURN_EXCEEDED);
        assert_eq!(status(0.5, 1.75, 2), SESSION_EXCEEDED);
        assert_eq!(status(NAN, NAN, 0), TURN_UNPRICED);
        assert_eq!(status(1., NAN, 0), TURN_EXCEEDED);
        assert_eq!(status(0., NAN, 0), SESSION_UNPRICED);
        assert_eq!(status(0., 2., 0), SESSION_EXCEEDED);
    }

    #[test]
    fn invalid_amounts_cannot_allow_a_request() {
        for (tokens, rate) in [
            (i64::MIN, 1.),
            (i64::MAX, 0.),
            (1, -1.),
            (1, NAN),
            (2, f64::MAX),
        ] {
            let result = check(tokens, 0, rate, 0., 0., NAN, NAN, 0., 1., 0.);
            assert_eq!(result.status, INVALID);
            assert!(result.forecast.is_nan());
        }
        for (limit, spent) in [(1., f64::INFINITY), (1., -1.), (f64::INFINITY, 0.)] {
            let result = check(1, 0, 1., 0., 0., NAN, limit, spent, NAN, 0.);
            assert_eq!(result.status, INVALID);
        }
    }
}
