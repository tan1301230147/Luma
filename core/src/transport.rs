//! Per-exchange HTTP/SSE driver. The platform supplies asynchronous sockets
//! and TLS, and passes original response bytes to AIMux without re-encoding.

const MAX_EVENT: usize = 64 * 1024 * 1024;
const ERROR_LIMIT: usize = 16 * 1024;

#[derive(PartialEq, Eq, Debug, Default)]
enum Phase {
    #[default]
    Waiting,
    Sending,
    Streaming,
    Diagnostic,
    Closed,
}

#[derive(Default)]
pub struct Exchange {
    phase: Phase,
    // A single allocation holds complete frames, pending data and an
    // unfinished line. Offsets stay valid across growth of the vector.
    ready: usize,
    line_start: usize,
    batch: Vec<u8>,
    skip_lf: bool,
    started: bool,
}

#[repr(C)]
pub struct Batch {
    bytes: *const u8,
    len: usize,
    kind: i32,
}

const INVALID: Batch = Batch {
    bytes: std::ptr::null(),
    len: 0,
    kind: -1,
};

impl Exchange {
    fn step(&mut self, action: u8, value: u16) -> u8 {
        match (&self.phase, action, value) {
            // The local request must match method, path and ephemeral token.
            (Phase::Waiting, 1, 7) => {
                self.phase = Phase::Sending;
                1
            }
            (Phase::Sending, 2, 200..=299) => {
                self.phase = Phase::Streaming;
                2
            }
            (Phase::Sending, 2, 100..=599) => {
                self.phase = Phase::Diagnostic;
                3
            }
            _ => 0,
        }
    }

    fn event(&mut self) {
        if self.batch.len() == self.ready {
            return;
        }
        let start = self.ready + 4;
        let raw = &self.batch[start..];
        let data = raw.trim_ascii();
        if data.is_empty() {
            self.batch.truncate(self.ready);
            return;
        }
        let size = if data == b"[DONE]" { 0 } else { data.len() };
        let offset = raw.len() - raw.trim_ascii_start().len();
        if offset != 0 && size != 0 {
            self.batch
                .copy_within(start + offset..start + offset + size, start);
        }
        self.batch[self.ready..start].copy_from_slice(&(size as u32).to_le_bytes());
        self.ready = start + size;
        self.batch.truncate(self.ready);
    }

    fn line(&mut self) -> Result<(), ()> {
        let mut line = &self.batch[self.line_start..];
        if !self.started {
            self.started = true;
            line = line.strip_prefix(b"\xef\xbb\xbf").unwrap_or(line);
        }
        if let Some(data) = line.strip_prefix(b"data:") {
            let len = data.strip_prefix(b" ").unwrap_or(data).len();
            let dest = self.line_start.max(self.ready + 4);
            if dest + len + 1 > self.ready + 4 + MAX_EVENT {
                return Err(());
            }
            // The first data: prefix provides space for the length word.
            let source = self.batch.len() - len;
            self.batch.copy_within(source.., dest);
            self.batch.truncate(dest + len);
            self.batch.push(b'\n');
        } else {
            let empty = line.is_empty();
            self.batch.truncate(self.line_start);
            if empty {
                self.event();
            }
        }
        self.line_start = self.batch.len();
        Ok(())
    }

    fn feed(&mut self, bytes: &[u8]) -> Result<i32, ()> {
        if self.phase == Phase::Diagnostic {
            let n = bytes.len().min(ERROR_LIMIT - self.batch.len());
            self.batch.extend_from_slice(&bytes[..n]);
            if n == 0 || self.batch.len() == ERROR_LIMIT {
                self.phase = Phase::Closed;
                return Ok(1);
            }
            return Ok(2);
        }
        if self.phase != Phase::Streaming {
            return Err(());
        }
        if self.ready > 0 {
            self.line_start -= self.ready;
            self.batch.drain(..self.ready);
            self.ready = 0;
        }
        if bytes.is_empty() {
            if self.line_start < self.batch.len() {
                self.line()?;
            }
            self.event();
            self.phase = Phase::Closed;
        }
        // Keep UTF-8 bytes intact across TCP boundaries, including split CRLF.
        let mut start = 0;
        for end in memchr::memchr2_iter(b'\r', b'\n', bytes) {
            let cr = bytes[end] == b'\r';
            if !(self.skip_lf && !cr && start == end) {
                if self.batch.len() - self.line_start + end - start >= MAX_EVENT {
                    return Err(());
                }
                self.batch.extend_from_slice(&bytes[start..end]);
                self.line()?;
            }
            self.skip_lf = cr;
            start = end + 1;
        }
        if start < bytes.len() {
            self.skip_lf = false;
            if self.batch.len() - self.line_start + bytes.len() - start > MAX_EVENT {
                return Err(());
            }
            self.batch.extend_from_slice(&bytes[start..]);
        }
        Ok(0)
    }
}

#[no_mangle]
pub extern "C" fn luma_exchange_new_v1() -> *mut Exchange {
    Box::into_raw(Box::<Exchange>::default())
}

/// # Safety
/// The handle is null or uniquely borrowed from luma_exchange_new_v1.
#[no_mangle]
pub unsafe extern "C" fn luma_exchange_step_v1(
    handle: *mut Exchange,
    action: u8,
    value: u16,
) -> u8 {
    unsafe { handle.as_mut() }.map_or(0, |state| state.step(action, value))
}

/// # Safety
/// The handle is uniquely borrowed. The input must be readable for len bytes
/// and must not alias the exchange. Returned memory lives until its next call.
#[no_mangle]
pub unsafe extern "C" fn luma_exchange_feed_v1(
    handle: *mut Exchange,
    bytes: *const u8,
    len: usize,
) -> Batch {
    let Some(state) = (unsafe { handle.as_mut() }) else {
        return INVALID;
    };
    let input = if len == 0 {
        &[]
    } else if bytes.is_null() || len > MAX_EVENT {
        state.phase = Phase::Closed;
        return INVALID;
    } else {
        unsafe { std::slice::from_raw_parts(bytes, len) }
    };
    match state.feed(input) {
        Ok(kind) => Batch {
            bytes: state.batch.as_ptr(),
            len: match kind {
                0 => state.ready,
                1 => state.batch.len(),
                _ => 0,
            },
            kind,
        },
        Err(()) => {
            state.phase = Phase::Closed;
            INVALID
        }
    }
}

/// # Safety
/// Pass a handle from luma_exchange_new_v1 exactly once, after all borrows.
#[no_mangle]
pub unsafe extern "C" fn luma_exchange_free_v1(handle: *mut Exchange) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn split_bom_utf8_and_mixed_line_endings() {
        let mut s = Exchange::default();
        for flags in 0..7 {
            assert_eq!(s.step(1, flags), 0);
        }
        assert_eq!(s.step(1, 7), 1);
        assert_eq!(s.step(1, 7), 0);
        assert_eq!(s.step(2, 201), 2);
        let stream = "\u{feff}data: 中文\r\ndata: 继续\r\n\r\n: comment\n\ndata: [DONE]";
        let mut result = vec![];
        for chunk in stream.as_bytes().chunks(1).chain([&[][..]]) {
            assert_eq!(s.feed(chunk), Ok(0));
            result.extend_from_slice(&s.batch[..s.ready]);
        }
        assert_eq!(&result[4..17], "中文\n继续".as_bytes());
        assert_eq!(&result[17..], &[0; 4]);
        assert_eq!(s.feed(b"late"), Err(()));
    }

    #[test]
    fn redirects_and_http_errors_are_diagnostic_only() {
        for status in [301, 307, 401, 500] {
            let mut s = Exchange::default();
            assert_eq!(s.step(1, 7), 1);
            assert_eq!(s.step(2, status), 3);
            assert_eq!(s.feed(b"x"), Ok(2));
            assert_eq!(s.feed(&[0; ERROR_LIMIT]), Ok(1));
            assert_eq!(s.batch.len(), ERROR_LIMIT);
            assert_eq!(s.step(1, 7), 0);
        }
    }
}
