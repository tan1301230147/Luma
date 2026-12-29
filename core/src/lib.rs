mod budget;
mod charges;
mod context;
mod markdown;
mod python;
mod route;
mod schedule;
mod speech;
mod storage;
mod tool_policy;
mod transport;
mod usage;
/// Offline, bounded arithmetic for the agent. Never evaluates code or runs a shell.
struct Parser<'a>(&'a [u8]);
impl Parser<'_> {
    fn take(&mut self, c: u8) -> bool {
        if self.0.first() == Some(&c) {
            self.0 = &self.0[1..];
            true
        } else {
            false
        }
    }
    fn expr(&mut self, min: u8) -> Option<f64> {
        let mut x = if self.take(b'(') {
            let a = self.expr(0)?;
            if !self.take(b')') {
                return None;
            }
            a
        } else if self.take(b'-') {
            -self.expr(3)?
        } else if self.take(b'+') {
            self.expr(3)?
        } else {
            let n = self
                .0
                .iter()
                .take_while(|b| b.is_ascii_digit() || **b == b'.')
                .count();
            let a = std::str::from_utf8(&self.0[..n])
                .ok()?
                .parse::<f64>()
                .ok()?;
            self.0 = &self.0[n..];
            a
        };
        while let Some(&op) = self.0.first() {
            let p = match op {
                b'+' | b'-' => 1,
                b'*' | b'/' => 2,
                _ => break,
            };
            if p < min {
                break;
            }
            self.0 = &self.0[1..];
            let y = self.expr(p + 1)?;
            x = match op {
                b'+' => x + y,
                b'-' => x - y,
                b'*' => x * y,
                _ => x / y,
            };
            if !x.is_finite() {
                return None;
            }
        }
        Some(x)
    }
}
fn calculate(s: &[u8]) -> Option<f64> {
    if s.len() > 256 {
        return None;
    }
    let b: Vec<u8> = s
        .iter()
        .copied()
        .filter(|v| !v.is_ascii_whitespace())
        .collect();
    let mut p = Parser(&b);
    let x = p.expr(0)?;
    (p.0.is_empty() && x.is_finite()).then_some(x)
}
/// # Safety
/// ptr must address len readable bytes during this call.
#[no_mangle]
pub unsafe extern "C" fn luma_calculate(ptr: *const u8, len: usize) -> f64 {
    if ptr.is_null() || len > 256 {
        return f64::NAN;
    }
    calculate(std::slice::from_raw_parts(ptr, len)).unwrap_or(f64::NAN)
}
#[test]
fn precedence() {
    assert_eq!(calculate(b"-(2+3)*4+6/3"), Some(-18.));
    assert_eq!(calculate(b"21*2"), Some(42.));
}
#[test]
fn invalid() {
    for s in ["", "1/0", "(2", "1 +", "42;foo", "1..1", "1/0+4"] {
        assert_eq!(calculate(s.as_bytes()), None)
    }
}
