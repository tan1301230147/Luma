use pulldown_cmark::{Event, Options, Parser, Tag, TagEnd};
use std::ffi::{c_char, CString};

fn without_urls(mut text: &str) -> String {
    let mut result = String::new();
    while let Some(pos) = text.find("http") {
        result.push_str(&text[..pos]);
        text = &text[pos..];
        if text.starts_with("https://") || text.starts_with("http://") {
            let end = text
                .find(|c: char| c.is_whitespace() || "，。！？；、）】".contains(c))
                .unwrap_or(text.len());
            text = &text[end..];
        } else {
            result.push_str("http");
            text = &text[4..];
        }
    }
    result.push_str(text);
    result
}

// Only the unconsumed suffix crosses FFI. Offsets returned to Dart count UTF-16 units.
fn segments(input: &str, finished: bool) -> (usize, Vec<(String, u16)>) {
    let mut cut = if finished { input.len() } else { 0 };
    let mut code = false;
    let mut link = false;
    let opts = Options::ENABLE_TABLES | Options::ENABLE_STRIKETHROUGH;
    if !finished {
        for (event, range) in Parser::new_ext(input, opts).into_offset_iter() {
            match event {
                Event::Start(Tag::CodeBlock(_)) => code = true,
                Event::End(TagEnd::CodeBlock) => code = false,
                Event::Start(Tag::Link { .. } | Tag::Image { .. }) => link = true,
                Event::End(TagEnd::Link | TagEnd::Image) => link = false,
                Event::End(TagEnd::Heading(_) | TagEnd::Paragraph | TagEnd::Item)
                    if input[..range.end].ends_with('\n')
                        || input[range.end..].starts_with('\n') =>
                {
                    cut = cut.max(range.end);
                }
                Event::SoftBreak | Event::HardBreak if !code && !link => cut = range.end,
                Event::Text(_) if !code && !link => {
                    for (i, c) in input[range.clone()].char_indices() {
                        let end = range.start + i + c.len_utf8();
                        if "。！？；".contains(c)
                            || (".?!".contains(c) && input[end..].starts_with(char::is_whitespace))
                            || (end.saturating_sub(cut) >= 180 && "，,、 ".contains(c))
                            || end.saturating_sub(cut) >= 420
                        {
                            cut = end;
                        }
                    }
                }
                _ => {}
            }
        }
    }
    let mut lines = Vec::new();
    let mut buf = String::new();
    let flush = |buf: &mut String, lines: &mut Vec<(String, u16)>| {
        let clean = buf.split_whitespace().collect::<Vec<_>>().join(" ");
        if clean.chars().any(char::is_alphanumeric) {
            let gap = match clean.chars().last() {
                Some('！' | '？' | '!' | '?') => 180,
                Some('。' | '.' | '；' | ';') => 150,
                Some('，' | ',' | '、' | '：' | ':') => 80,
                _ => 0,
            };
            lines.push((clean, gap));
        }
        buf.clear();
    };
    code = false;
    let mut count = 0;
    for (event, range) in Parser::new_ext(&input[..cut], opts).into_offset_iter() {
        match event {
            Event::Start(Tag::CodeBlock(_)) => code = true,
            Event::End(TagEnd::CodeBlock) => code = false,
            Event::Text(t) | Event::Code(t) if !code => {
                for c in without_urls(&t).chars() {
                    buf.push(c);
                    count += 1;
                    let target = segment_target(lines.len());
                    let sentence = "。！？；!?;".contains(c);
                    if count >= 140
                        || (sentence && count >= target)
                        || (count >= (target * 2).min(100) && "，,、 ".contains(c))
                    {
                        flush(&mut buf, &mut lines);
                        count = 0;
                    }
                }
            }
            Event::End(TagEnd::TableCell) => buf.push(' '),
            Event::SoftBreak
            | Event::HardBreak
            | Event::End(
                TagEnd::Paragraph
                | TagEnd::Heading(_)
                | TagEnd::Item
                | TagEnd::TableRow
                | TagEnd::TableHead,
            ) => {
                flush(&mut buf, &mut lines);
                // A streamed prefix also ends in a synthetic paragraph event.
                if matches!(
                    event,
                    Event::SoftBreak | Event::HardBreak | Event::End(TagEnd::Heading(_))
                ) || input[..range.end].ends_with('\n')
                    || input[range.end..].starts_with('\n')
                {
                    if let Some((_, gap)) = lines.last_mut() {
                        *gap = 300;
                    }
                }
                count = 0;
            }
            _ => {}
        }
    }
    flush(&mut buf, &mut lines);
    // Join short headings and adjacent list items already available in this batch.
    // Never wait for more streamed text just to fill a segment.
    let mut grouped: Vec<(String, u16)> = Vec::new();
    for (line, gap) in lines {
        let target = segment_target(grouped.len().saturating_sub(1));
        if let Some((prev, prev_gap)) = grouped.last_mut() {
            let len = prev.chars().count();
            if len < target && len + 2 + line.chars().count() <= (target * 2 + 16).min(140) {
                if !prev.ends_with([
                    '。', '！', '？', '；', '：', '，', '.', '!', '?', ':', ';', ',',
                ]) {
                    prev.push(if prev.is_ascii() { '.' } else { '。' });
                }
                if line.starts_with(|c: char| c.is_ascii_alphanumeric()) {
                    prev.push(' ');
                }
                prev.push_str(&line);
                *prev_gap = gap;
                continue;
            }
        }
        grouped.push((line, gap));
    }
    (input[..cut].encode_utf16().count(), grouped)
}

// Grow the synthesis workload gradually. A long second batch can otherwise
// take longer to synthesize than the short first utterance takes to play.
fn segment_target(index: usize) -> usize {
    match index {
        0 => 16,
        1 => 24,
        2 => 40,
        _ => 60,
    }
}

/// # Safety
/// Input points to len readable UTF-8 bytes. Free the returned JSON once with luma_free.
#[no_mangle]
pub unsafe extern "C" fn luma_speech_segments(
    ptr: *const u8,
    len: usize,
    finished: u8,
) -> *mut c_char {
    if ptr.is_null() || len > 4 * 1024 * 1024 {
        return std::ptr::null_mut();
    }
    let Ok(input) = std::str::from_utf8(std::slice::from_raw_parts(ptr, len)) else {
        return std::ptr::null_mut();
    };
    let json = serde_json::json!(segments(input, finished != 0)).to_string();
    CString::new(json).map_or(std::ptr::null_mut(), CString::into_raw)
}

#[cfg(test)]
fn drain(input: &str, finished: bool) -> (usize, Vec<String>) {
    let (used, lines) = segments(input, finished);
    (used, lines.into_iter().map(|(text, _)| text).collect())
}

#[test]
fn speech_pauses_follow_real_boundaries() {
    let words = "长".repeat(140);
    let text = format!("{words}{}。{}。\n\n继续", "句".repeat(28), "段".repeat(46));
    let gaps: Vec<_> = segments(&text, true).1.into_iter().map(|x| x.1).collect();
    assert_eq!(gaps, [0, 150, 300, 0]);
    assert_eq!(segments("你好！未完", false).1[0].1, 180);
    assert_eq!(segments("前文，", true).1[0].1, 80);
}

#[test]
fn speak_only_settled_prose() {
    let first = "**版本** 3.14 和 [主页](https://example.org)。";
    let s = format!("{first}还没结束");
    assert_eq!(
        drain(&s, false),
        (
            first.encode_utf16().count(),
            vec!["版本 3.14 和 主页。".into()]
        )
    );
    assert_eq!(drain("没有句号", false).0, 0);
    assert_eq!(drain("没有句号", true).1, ["没有句号"]);
    assert!(drain("```dart\nprint('不能读。');\n", false).1.is_empty());
    assert_eq!(
        drain("```dart\nprint('不能读。');\n```\n\n结束！", true).1,
        ["结束！"]
    );
    assert_eq!(
        drain("😊查看 https://example.com/a 后继续。", true).1,
        ["😊查看 后继续。"]
    );
}

#[test]
fn short_opening_and_grouped_paragraphs() {
    let opening = "第一段内容，先让读者听到一句完整的话。";
    let body = "这里继续介绍后面的内容。".repeat(15);
    let text = format!("{opening}{body}");
    let lines = drain(&text, true).1;
    assert_eq!(lines[0], opening);
    assert!(lines[1].chars().count() <= 36);
    assert_eq!(lines.concat(), text);
    assert!(lines.iter().all(|line| line.chars().count() <= 140));
    assert_eq!(
        drain("# 小结\n\n接下来继续。\n\n还有第二句。", true).1,
        ["小结。接下来继续。还有第二句。"]
    );
}

#[test]
fn title_and_attached_url() {
    assert_eq!(drain("# 小结\n\n下一句还在生成", false).1, ["小结"]);
    assert_eq!(
        drain("详见https://example.org/x，稍后再读。", true).1,
        ["详见，稍后再读。"]
    );
    assert_eq!(
        drain("我们用 `Next.js` 和 SQL。", true).1,
        ["我们用 Next.js 和 SQL。"]
    );
}
