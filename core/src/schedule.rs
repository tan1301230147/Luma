//! One run advances at effect boundaries. Both the step and the action are
//! owned by the caller, so independent runs never share a queue or a handle.
use crate::tool_policy::MAX_ROUNDS;

// Keep in sync with _Action in native_schedule.dart. Terminal actions never dispatch.
const BUDGET: u8 = 0;
const RESERVE: u8 = 1;
const SEND: u8 = 2;
const SEAL: u8 = 3;
const IMAGES: u8 = 4;
const VALIDATE: u8 = 5;
const SAVE: u8 = 6;
const EXECUTE: u8 = 7;
const APPEND: u8 = 8;
const DONE: u8 = 9;
const DISCARD: u8 = 10;
const STOPPED: u8 = 11;
const INCOMPLETE: u8 = 12;
const FAILED: u8 = 13;
const INVALID: u8 = 14;

const STOP: u16 = 1;
const THREW: u16 = 2;
const ENDED: u16 = 4;
const TEXT: u16 = 8;
const CALLS: u16 = 16;
const PICTURES: u16 = 32;
const FAILURE: u16 = 64;
const LENGTH: u16 = 128;

#[repr(C)]
#[derive(Debug)]
pub struct Decision {
    step: i64,
    action: u8,
    suffix: u8,
}

/// Complete the current action. Only APPEND after a billed, validated and
/// executed tool batch can return to BUDGET. No data is retained or allocated.
#[no_mangle]
pub extern "C" fn luma_agent_schedule_v2(action: u8, step: i64, flags: u16) -> Decision {
    let next = |action| Decision {
        step,
        action,
        suffix: 0,
    };
    if !(0..=MAX_ROUNDS).contains(&step)
        || action > INVALID
        || flags >= (LENGTH << 1)
        || (flags & LENGTH != 0 && flags & FAILURE == 0)
    {
        return next(INVALID);
    }
    if action >= DONE {
        return next(action);
    }
    if flags & STOP != 0 {
        // A stop during reservation withdraws the unsent row. Once sent,
        // retain even a partial answer and the associated usage.
        let suffix =
            action == SEND && flags & ENDED != 0 && (flags & FAILURE == 0 || flags & LENGTH != 0);
        return Decision {
            suffix: u8::from(suffix),
            ..next(if action == RESERVE { DISCARD } else { STOPPED })
        };
    }
    if flags & (THREW | FAILURE) != 0 {
        return Decision {
            // An SDK exception after an observed completion must not discard
            // the known answer. Do not expose a filtered or rejected output.
            suffix: u8::from(
                action == SEND && (flags & LENGTH != 0 || flags & (ENDED | FAILURE) == ENDED),
            ),
            ..next(FAILED)
        };
    }
    next(match action {
        BUDGET => RESERVE,
        RESERVE => SEND,
        SEND if flags & ENDED == 0 => INCOMPLETE,
        SEND => {
            return Decision {
                suffix: 1,
                ..next(SEAL)
            }
        }
        // Count the actual output after the suffix and image label callbacks.
        SEAL if flags & PICTURES != 0 => IMAGES,
        SEAL | IMAGES if flags & CALLS != 0 => VALIDATE,
        SEAL | IMAGES if flags & TEXT != 0 => SAVE,
        SEAL | IMAGES => INCOMPLETE,
        VALIDATE if flags & CALLS != 0 && step < MAX_ROUNDS => SAVE,
        SAVE if flags & CALLS == 0 => DONE,
        SAVE if step < MAX_ROUNDS => EXECUTE,
        EXECUTE if step < MAX_ROUNDS => APPEND,
        APPEND if step < MAX_ROUNDS => {
            return Decision {
                step: step + 1,
                ..next(BUDGET)
            }
        }
        _ => INVALID,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn advance(action: u8, step: i64, flags: u16) -> u8 {
        luma_agent_schedule_v2(action, step, flags).action
    }

    #[test]
    fn only_a_successful_batch_can_continue() {
        for step in 0..MAX_ROUNDS {
            for (action, flags, target) in [
                (BUDGET, 0, RESERVE),
                (RESERVE, 0, SEND),
                (SEND, ENDED, SEAL),
                (SEAL, PICTURES | CALLS, IMAGES),
                (IMAGES, TEXT | CALLS, VALIDATE),
                (VALIDATE, CALLS, SAVE),
                (SAVE, CALLS, EXECUTE),
                (EXECUTE, 0, APPEND),
                (APPEND, 0, BUDGET),
            ] {
                let decision = luma_agent_schedule_v2(action, step, flags);
                assert_eq!(decision.action, target);
                assert_eq!(decision.step, step + i64::from(action == APPEND));
                assert_eq!(advance(action, step, flags | THREW), FAILED);
                assert_eq!(
                    advance(action, step, flags | STOP | THREW),
                    if action == RESERVE { DISCARD } else { STOPPED }
                );
            }
        }
        for action in [VALIDATE, SAVE, EXECUTE, APPEND] {
            assert_eq!(advance(action, MAX_ROUNDS, CALLS), INVALID);
        }
        assert_eq!(advance(SEAL, MAX_ROUNDS, TEXT), SAVE);
        assert_eq!(advance(SAVE, MAX_ROUNDS, 0), DONE);
        assert_eq!(advance(SEND, 0, TEXT | CALLS), INCOMPLETE);
        assert_eq!(advance(SEAL, 0, 0), INCOMPLETE);
    }

    #[test]
    fn completed_text_survives_a_secondary_sdk_failure() {
        for (flags, suffix) in [
            (THREW, 0),
            (ENDED | THREW, 1),
            (ENDED | THREW | TEXT, 1),
            (ENDED | THREW | FAILURE, 0),
            (ENDED | THREW | FAILURE | LENGTH, 1),
        ] {
            let decision = luma_agent_schedule_v2(SEND, 0, flags);
            assert_eq!(decision.action, FAILED);
            assert_eq!(decision.suffix, suffix);
        }
    }

    #[test]
    fn bad_inputs_and_terminal_actions_cannot_dispatch() {
        for action in DONE..=u8::MAX {
            for flags in [0, ENDED | CALLS, THREW, STOP] {
                assert_eq!(advance(action, 0, flags), action.min(INVALID));
            }
        }
        for step in [-1, MAX_ROUNDS + 1, i64::MAX] {
            assert_eq!(advance(RESERVE, step, 0), INVALID);
        }
        for flags in [u16::MAX, LENGTH << 1, LENGTH] {
            assert_eq!(advance(RESERVE, 0, flags), INVALID);
        }
    }

    #[test]
    fn no_failure_offers_another_request() {
        for step in 0..=MAX_ROUNDS {
            for flags in [FAILURE, FAILURE | ENDED, FAILURE | TEXT, FAILURE | THREW] {
                assert_eq!(advance(SEND, step, flags), FAILED);
            }
        }
    }
}
