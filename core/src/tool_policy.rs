//! Stateless selection and validation of client tool calls.
use std::collections::HashSet;

// Capability flags supplied by the current request, never by model events.
const TEST: u16 = 1;
const PROBE: u16 = 2;
const FUNCTION: u16 = 4;
const CLOCK: u16 = 8;
const ALLOW_SCRIPT: u16 = 16;
const SCRIPT: u16 = 32;
const KIMI: u16 = 64;
const APPROVAL: u16 = 128;

const ASK_USER: u16 = 256;
const SHOW_RESULT: u16 = 512;

// Declaration mask and dispatch routes. Python and MCP route through consent.
const CALCULATE: u8 = 1;
const TIME: u8 = 2;
const PYTHON: u8 = 4;
const SEARCH: u8 = 8;
const MCP: u8 = 16;
const BUDGET: u8 = 32;
const ASK: u8 = 64;
const SHOW: u8 = 128;
pub(crate) const MAX_ROUNDS: i64 = 4;
const MAX_CALLS: usize = 8;
const MAX_WORDS: usize = 262_144;

#[no_mangle]
pub extern "C" fn luma_tool_select_v3(flags: u16, step: i64) -> u8 {
    if flags & (TEST | FUNCTION) != FUNCTION || !(0..MAX_ROUNDS).contains(&step) {
        return 0;
    }
    let mut mask = 0;
    let probe = flags & PROBE != 0;
    if probe {
        if flags & KIMI == 0 {
            mask |= CALCULATE;
        }
    } else {
        if flags & ASK_USER != 0 {
            mask |= ASK;
        }
        if flags & SHOW_RESULT != 0 {
            mask |= SHOW;
        }
        if flags & CLOCK != 0 {
            mask |= TIME;
        }
        if flags & (ALLOW_SCRIPT | SCRIPT) == ALLOW_SCRIPT | SCRIPT {
            mask |= PYTHON;
        }
    }
    if flags & KIMI != 0 {
        mask |= SEARCH;
    }
    if !probe && flags & APPROVAL != 0 {
        mask |= MCP;
    }
    mask
}

#[repr(C)]
#[derive(Default, Debug)]
pub struct Plan {
    count: i32,
    // High bits index the original event. Low byte is a route and budget bit.
    slots: [u32; MAX_CALLS],
}

#[derive(Debug)]
#[repr(i32)]
enum Error {
    Malformed = -1,
    Mcp = -2,
    Limit = -3,
    Unavailable = -4,
    Duplicate = -5,
    Query = -6,
    Expression = -7,
    Script = -8,
}

fn name<'a>(words: &mut &'a [u16]) -> Result<&'a [u16], Error> {
    let (&len, rest) = words.split_first().ok_or(Error::Malformed)?;
    let (value, rest) = rest
        .split_at_checked(len as usize)
        .ok_or(Error::Malformed)?;
    *words = rest;
    Ok(value)
}

fn alias_ok(name: &[u16]) -> bool {
    (5..=64).contains(&name.len())
        && name[..4].iter().copied().eq("mcp_".encode_utf16())
        && name[4..].iter().all(|&c| {
            u8::try_from(c).is_ok_and(|c| c.is_ascii_alphanumeric() || matches!(c, b'-' | b'_'))
        })
}

fn route(name: &[u16], aliases: &HashSet<&[u16]>) -> Result<u8, Error> {
    let matches = |s: &str| name.len() == s.len() && name.iter().copied().eq(s.encode_utf16());
    if matches("calculate") {
        Ok(CALCULATE)
    } else if matches("local_time") {
        Ok(TIME)
    } else if matches("ask_user") {
        Ok(ASK)
    } else if matches("show_result") {
        Ok(SHOW)
    } else if matches("skill_python") {
        Ok(PYTHON)
    } else if matches("kimi_search") {
        Ok(SEARCH)
    } else if aliases.contains(name) {
        Ok(MCP)
    } else {
        Err(Error::Unavailable)
    }
}

fn plan(flags: u16, step: i64, words: &[u16]) -> Result<Plan, Error> {
    let (&count, mut rest) = words.split_first().ok_or(Error::Malformed)?;
    let mut aliases = HashSet::new();
    let mut allowed = luma_tool_select_v3(flags, step);
    if count == 0 {
        allowed &= !MCP;
    }
    for _ in 0..count {
        let alias = name(&mut rest)?;
        if flags & APPROVAL == 0
            || !alias_ok(alias)
            || (!aliases.insert(alias) && allowed & MCP != 0)
        {
            return Err(Error::Mcp);
        }
    }

    let mut batch = [(0, &[][..], 0); MAX_CALLS];
    let mut result = Plan::default();
    let mut index = 0;
    while !rest.is_empty() {
        if allowed == 0 {
            return Err(Error::Limit);
        }
        let [id, args, shape, tail @ ..] = rest else {
            return Err(Error::Malformed);
        };
        rest = tail;
        let tool = name(&mut rest)?;
        let action = route(tool, &aliases)?;
        if allowed & action == 0 {
            return Err(Error::Unavailable);
        }
        if *args == 0 || shape & !15 != 0 || (matches!(action, ASK | SHOW) && shape & 8 == 0) {
            return Err(Error::Malformed);
        }
        if action == PYTHON && shape & 4 == 0 {
            return Err(Error::Script);
        }
        let len = result.count as usize;
        let previous = batch[..len].iter().position(|entry| entry.0 == *id);
        let entry = (*id, tool, *args);
        if *id == 0 || previous.is_some_and(|slot| batch[slot] != entry) {
            return Err(Error::Duplicate);
        }
        if action == SEARCH && shape & 2 == 0 {
            return Err(Error::Query);
        }
        if action == CALCULATE && shape & 1 == 0 {
            return Err(Error::Expression);
        }
        let slot = previous.unwrap_or(len);
        if slot >= MAX_CALLS {
            return Err(Error::Limit);
        }
        if previous.is_none() {
            result.count += 1;
            batch[slot] = entry;
        }
        let dispatch = match action {
            // Offline scripts still require per-call consent. Only external
            // services carry an unknown tool cost. Model follow-ups are metered.
            MCP | SEARCH => action | BUDGET,
            _ => action,
        };
        // The first occurrence fixes order, the last supplies the output object.
        result.slots[slot] = index << 8 | u32::from(dispatch);
        index += 1;
    }
    Ok(result)
}

/// Input is alias count, length-prefixed UTF-16 aliases, then records of
/// (ID token, argument token, shape flags, length-prefixed UTF-16 name).
/// Tokens identify exact strings within this batch. ID zero was used earlier.
///
/// # Safety
/// A non-null input points to len readable, aligned u16 words for this call.
/// No input is retained. The result is returned by value, even on failure.
#[no_mangle]
pub unsafe extern "C" fn luma_tool_plan_v3(
    flags: u16,
    step: i64,
    ptr: *const u16,
    len: usize,
) -> Plan {
    let result = if ptr.is_null() || !ptr.is_aligned() || len > MAX_WORDS {
        Err(Error::Malformed)
    } else {
        plan(flags, step, std::slice::from_raw_parts(ptr, len))
    };
    result.unwrap_or_else(|error| Plan {
        count: error as i32,
        ..Plan::default()
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn push_name(words: &mut Vec<u16>, name: &str) {
        words.push(name.encode_utf16().count() as u16);
        words.extend(name.encode_utf16());
    }

    fn run(words: &[u16]) -> Plan {
        unsafe {
            luma_tool_plan_v3(
                FUNCTION | CLOCK | ALLOW_SCRIPT | SCRIPT | KIMI | APPROVAL,
                0,
                words.as_ptr(),
                words.len(),
            )
        }
    }

    #[test]
    fn malformed_input_never_returns_a_partial_dispatch() {
        let invalid = Error::Malformed as i32;
        unsafe {
            assert_eq!(
                luma_tool_plan_v3(FUNCTION, 0, std::ptr::null(), 0).count,
                invalid
            );
            let long = vec![0; MAX_WORDS + 1];
            assert_eq!(run(&long).count, invalid);
        }
        for words in [&[][..], &[1], &[1, 2, 123], &[0, 1], &[0, 1, 1, 1, 32]] {
            assert_eq!(run(words).count, invalid);
        }
        let mut words = vec![0, 1, 1, 0];
        push_name(&mut words, "local_time");
        assert_eq!(run(&words).count, 1);
        words.extend([2, 1, 0, 5]);
        let broken = run(&words);
        assert_eq!(broken.count, invalid);
        assert_eq!(broken.slots, [0; MAX_CALLS]);
    }

    #[test]
    fn budget_and_approval_routes_are_explicit_and_ordered() {
        let mut words = vec![1];
        push_name(&mut words, "mcp_read");
        for (id, name, shape) in [
            (1, "skill_python", 4),
            (2, "local_time", 0),
            (3, "mcp_read", 0),
            (4, "kimi_search", 2),
        ] {
            words.extend([id, id, shape]);
            push_name(&mut words, name);
        }
        let result = run(&words);
        assert_eq!(result.count, 4);
        assert_eq!(&result.slots[..4], &[0x04, 0x102, 0x230, 0x328]);
        words.extend([6, 1, 0]);
        push_name(&mut words, "mcp_write");
        assert_eq!(run(&words).count, Error::Unavailable as i32);
        assert_eq!(run(&words).slots, [0; MAX_CALLS]);
    }

    #[test]
    fn interactive_tools_require_grants_and_valid_shapes() {
        for (name, grant, route) in [
            ("ask_user", ASK_USER, 64),
            ("show_result", SHOW_RESULT, 128),
        ] {
            let mut words = vec![0, 1, 1, 8];
            push_name(&mut words, name);
            assert!(plan(FUNCTION, 0, &words).is_err());
            assert_eq!(plan(FUNCTION | grant, 0, &words).unwrap().slots[0], route);
            words[3] = 0;
            assert!(plan(FUNCTION | grant, 0, &words).is_err());
        }
    }

    #[test]
    fn function_gate_and_probe_are_isolated() {
        let select = luma_tool_select_v3;
        assert_eq!(select(FUNCTION | CLOCK, 0), TIME);
        assert_eq!(select(FUNCTION, 0), 0);
        assert_eq!(select(FUNCTION | ALLOW_SCRIPT | SCRIPT, 0), PYTHON);
        assert_eq!(select(FUNCTION | ALLOW_SCRIPT, 0), 0);
        assert_eq!(select(FUNCTION | SCRIPT, 0), 0);
        assert_eq!(select(FUNCTION | PROBE, 0), CALCULATE);
        assert_eq!(select(FUNCTION | PROBE | KIMI, 0), SEARCH);
        assert_eq!(
            select(CLOCK | ALLOW_SCRIPT | SCRIPT | APPROVAL | KIMI, 0),
            0
        );
    }

    #[test]
    fn probes_never_grant_script_or_mcp_access() {
        let select = luma_tool_select_v3;
        for flags in 0..1024 {
            assert_eq!(select(flags | TEST, 0), 0);
            assert_eq!(select(flags, -1), 0);
            assert_eq!(select(flags, 4), 0);
            assert_eq!(
                select(flags | PROBE, 0) & (PYTHON | MCP | TIME | ASK | SHOW),
                0
            );
            assert_eq!(select(flags & !FUNCTION, 0), 0);
            assert_eq!(select(flags & !PROBE, 0) & CALCULATE, 0);
            assert_eq!(select(flags & !ALLOW_SCRIPT, 0) & PYTHON, 0);
        }
    }
}
