use super::{events, Boundary};
use pulldown_cmark::{Event, Options, Parser, Tag, TagEnd};
use serde_json::json;
use std::ffi::{c_char, CString};

#[derive(Default)]
struct Stream {
    // Only raw input is retained. Presentation-only closers never enter source.
    source: String,
    // Source byte offset and event count before each top-level child.
    blocks: Vec<Boundary>,
}

impl Stream {
    fn update(&mut self, input: &str, rich: bool) -> Option<String> {
        // Document-wide definitions can change earlier links. Formula
        // placeholders are numbered and restored in Dart on each request.
        let shared = if rich
            || input.contains("]:")
            || self.source.contains("]:")
            || input.contains('\u{e000}')
            || self.source.contains('\u{e000}')
        {
            0
        } else {
            self.source
                .bytes()
                .zip(input.bytes())
                .take_while(|(a, b)| a == b)
                .count()
        };
        // Reparse the block containing the edit and two predecessors. In
        // particular, appending a delimiter can change a paragraph to a table.
        let touched = self.blocks.partition_point(|b| b.start < shared);
        let mut keep = touched.saturating_sub(3);
        let (mut start, mut count) = if keep == 0 {
            (0, 0)
        } else {
            (self.blocks[keep].start, self.blocks[keep].count)
        };
        for (i, b) in self.blocks[..touched].iter().enumerate().skip(keep) {
            if let Some(end) = b.sealed.filter(|end| *end <= shared) {
                keep = i + 1;
                start = end;
                count = b.count + 1;
            }
        }
        let tail = &input[start..];
        let display = if rich { None } else { complete(tail) };
        let mut offsets = Vec::new();
        let mut result = events(
            display.as_deref().unwrap_or(tail),
            rich,
            !rich,
            &mut offsets,
        )?;
        if result.len() + count > 30000 {
            return None;
        }
        // An intentionally suppressed first token must not trigger the
        // selectable raw-source fallback.
        if display.is_some() && result.is_empty() && keep == 0 {
            result.push(json!(["text", ""]));
        }
        self.blocks.truncate(keep);
        self.blocks.extend(offsets.into_iter().map(|b| Boundary {
            start: start + b.start,
            count: count + b.count,
            sealed: b.sealed.map(|end| start + end),
        }));
        self.source.clear();
        self.source.push_str(input);
        Some(format!("[{keep},{}]", serde_json::Value::Array(result)))
    }
}

// Inspect unmatched punctuation only in literal text from the last open
// paragraph. The parser already accounted for escapes, inline code, links,
// fenced blocks and matched delimiters.
fn complete(source: &str) -> Option<String> {
    let line = source.rsplit(['\n', '\r']).next()?.trim_start();
    if line.is_empty() || line.len() > 8192 {
        return None;
    }
    if !line.contains(['*', '_', '`', '~', '[', '$', '|', '\\']) {
        return None;
    }
    let base = source.len() - line.len();
    let mut literal = Vec::new();
    let mut inline = false;
    let mut table = false;
    for (event, range) in Parser::new_ext(
        source,
        Options::ENABLE_TABLES | Options::ENABLE_STRIKETHROUGH | Options::ENABLE_TASKLISTS,
    )
    .into_offset_iter()
    {
        match event {
            Event::Start(Tag::CodeBlock(_)) => inline = false,
            Event::Start(Tag::Table(_)) => table = true,
            Event::End(TagEnd::Table) if range.end < source.len() => table = false,
            Event::Start(Tag::TableCell) => {
                literal.clear();
                inline = true;
            }
            Event::Start(Tag::Paragraph | Tag::Heading { .. } | Tag::Item) => inline = true,
            Event::End(
                TagEnd::Paragraph | TagEnd::Heading(_) | TagEnd::TableCell | TagEnd::Item,
            ) => inline = false,
            Event::Text(_) if inline && range.end > base => {
                for (i, c) in source[range.start.max(base)..range.end].char_indices() {
                    let pos = i + range.start.max(base);
                    if matches!(c, '*' | '_' | '`' | '~' | '[' | '$' | '|')
                        && !source[..pos].ends_with('\\')
                    {
                        literal.push((pos, c));
                    }
                }
            }
            _ => {}
        }
    }
    if !table && line.starts_with('|') && literal.first() == Some(&(base, '|')) {
        return Some(source[..base].to_owned());
    }
    let mut pending: Vec<&str> = Vec::new();
    let mut i = 0;
    let mut end = source.len();
    let mut insert = String::new();
    while i < literal.len() {
        let (at, c) = literal[i];
        i += 1;
        while i < literal.len() && literal[i].1 == c && literal[i].0 == literal[i - 1].0 + 1 {
            i += 1;
        }
        let after = literal[i - 1].0 + 1;
        let run = &source[at..after];
        let rest = &source[after..];
        if c == '[' {
            if let Some((label, url)) = rest.split_once("](") {
                if !label.contains(['[', ']']) && !url.contains([')', ' ']) {
                    if source[..at].ends_with('!') {
                        end = at - 1;
                    } else {
                        end = at;
                        insert = label.to_owned();
                    }
                    break;
                }
            } else if !rest.contains(']') && source[..at].ends_with('!') {
                end = at - 1;
                break;
            }
        } else if c == '$' {
            if !rest.contains('$')
                && (run == "$$"
                    || (!rest.starts_with(|c: char| c.is_ascii_digit())
                        && rest.contains(['\\', '_', '^', '{', '='])))
            {
                end = at;
                break;
            }
        } else if c == '`' {
            if rest.is_empty() {
                end = at;
            } else {
                insert = run.to_string();
            }
            break;
        } else if matches!(c, '*' | '_' | '~') && run.len() <= 3 && (c != '~' || run.len() == 2) {
            if rest.starts_with(char::is_whitespace)
                || source[..at].ends_with(|c: char| c.is_ascii_alphanumeric())
            {
                continue;
            }
            if rest.is_empty() {
                end = at;
                break;
            }
            pending.push(run);
        }
    }
    if end == source.len() && pending.is_empty() && insert.is_empty() {
        return None;
    }
    let mut text = source[..end].to_owned();
    text.push_str(&insert);
    for closer in pending.into_iter().rev() {
        text.push_str(closer);
    }
    Some(text)
}

#[no_mangle]
pub extern "C" fn luma_markdown_stream_new() -> *mut std::ffi::c_void {
    Box::into_raw(Box::<Stream>::default()).cast()
}

/// # Safety
/// handle is exclusively owned during the call. ptr addresses len readable bytes.
#[no_mangle]
pub unsafe extern "C" fn luma_markdown_stream_parse(
    handle: *mut std::ffi::c_void,
    ptr: *const u8,
    len: usize,
    rich: u8,
) -> *mut c_char {
    if handle.is_null() {
        return std::ptr::null_mut();
    }
    let stream = &mut *handle.cast::<Stream>();
    let result = if ptr.is_null() || len > 1024 * 1024 {
        None
    } else {
        std::str::from_utf8(std::slice::from_raw_parts(ptr, len))
            .ok()
            .and_then(|input| stream.update(input, rich != 0))
    };
    match result {
        Some(s) => CString::new(s).map_or(std::ptr::null_mut(), CString::into_raw),
        None => {
            *stream = Stream::default();
            std::ptr::null_mut()
        }
    }
}

/// # Safety
/// Called once per live handle after its final parse.
#[no_mangle]
pub unsafe extern "C" fn luma_markdown_stream_free(handle: *mut std::ffi::c_void) {
    if !handle.is_null() {
        drop(Box::from_raw(handle.cast::<Stream>()));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    #[test]
    fn keeps_only_untouched_prefix() {
        let mut stream = Stream::default();
        let mut snapshot = Vec::<Value>::new();
        for text in [
            "一\n\n二\n\n三\n\n四\n\n五\n\n六",
            "一\n\n二\n\n三\n\n四\n\n五\n\n六七",
            "一\n\n二\n\n三\n\n四\n\n五\n\n# 新",
            "新",
        ] {
            let (keep, delta): (usize, Vec<Value>) =
                serde_json::from_str(&stream.update(text, false).unwrap()).unwrap();
            if text.ends_with('七') {
                assert!(keep > 0);
            }
            snapshot.truncate(keep * 3);
            snapshot.extend(delta);
            assert_eq!(
                Value::Array(snapshot.clone()).to_string(),
                super::super::render(text, false)
            );
        }
    }

    #[test]
    fn line_endings_and_closed_fence() {
        let mut s = Stream::default();
        assert_eq!(complete("- ```rust\n  **abc"), None);
        assert_eq!(complete("成本 $100=一百元"), None);
        assert_eq!(complete("|a|b|\n|---|---|\n|$x_i|可以看到|"), None);
        let first = "a\r\rb\r\rc\r\rd\r\re";
        s.update(first, false).unwrap();
        let (keep, events): (usize, Vec<Value>) =
            serde_json::from_str(&s.update(&format!("{first}f"), false).unwrap()).unwrap();
        assert_eq!(keep + events.len() / 3, 5);
        let prefix = "正文\n\n```rust\nfn main() {}\n```\n\n尾";
        s.update(prefix, false).unwrap();
        let (keep, events): (usize, Vec<Value>) =
            serde_json::from_str(&s.update(&format!("{prefix}部"), false).unwrap()).unwrap();
        assert_eq!(keep, 2);
        assert_eq!(events[1][1], "尾部");
    }

    #[test]
    fn rejects_invalid_stream_input_and_recovers() {
        let handle = luma_markdown_stream_new();
        unsafe {
            for (ptr, len) in [
                (std::ptr::null(), 0),
                ([255u8].as_ptr(), 1),
                (b"x".as_ptr(), 1048577),
            ] {
                assert!(luma_markdown_stream_parse(handle, ptr, len, 0).is_null());
            }
            let result = luma_markdown_stream_parse(handle, b"ok".as_ptr(), 2, 0);
            assert!(!result.is_null());
            super::super::luma_free(result);
            luma_markdown_stream_free(handle);
        }
    }
}
