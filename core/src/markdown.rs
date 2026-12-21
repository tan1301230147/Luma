use pulldown_cmark::{CodeBlockKind, Event, Options, Parser, Tag};
use serde_json::{json, Value};
use std::{
    ffi::{c_char, CString},
    sync::OnceLock,
};
use syntect::{
    easy::HighlightLines, highlighting::ThemeSet, parsing::SyntaxSet, util::LinesWithEndings,
};

mod stream;

fn highlight(text: &str, lang: &str) -> Vec<Value> {
    static SYNTAX: OnceLock<SyntaxSet> = OnceLock::new();
    static THEMES: OnceLock<ThemeSet> = OnceLock::new();
    if lang.is_empty() || text.len() > 65536 || text.lines().any(|l| l.len() > 2048) {
        return vec![];
    }
    let ss = SYNTAX.get_or_init(SyntaxSet::load_defaults_newlines);
    let ts = THEMES.get_or_init(ThemeSet::load_defaults);
    let alias = match lang {
        "ts" | "typescript" | "jsx" | "tsx" => "js",
        "sh" | "shell" => "bash",
        "dart" => "java",
        _ => lang,
    };
    let Some(syn) = ss.find_syntax_by_token(alias) else {
        return vec![];
    };
    let Some(theme) = ts.themes.get("base16-ocean.dark") else {
        return vec![];
    };
    let mut h = HighlightLines::new(syn, theme);
    let mut chunks = vec![];
    for line in LinesWithEndings::from(text) {
        let Ok(pieces) = h.highlight_line(line, ss) else {
            return vec![];
        };
        for (style, s) in pieces {
            let c = style.foreground;
            let rgb = (c.r as u32) << 16 | (c.g as u32) << 8 | c.b as u32;
            chunks.push(json!([rgb, s]));
        }
        if chunks.len() > 12000 {
            return vec![];
        }
    }
    chunks
}
fn render(source: &str, rich: bool) -> String {
    let events = events(source, rich, false, &mut Vec::new());
    Value::Array(events.unwrap_or_default()).to_string()
}

#[derive(Clone, Copy)]
struct Boundary {
    start: usize,
    count: usize,
    // First byte of the next line after an explicit closing fence.
    sealed: Option<usize>,
}

fn events(
    source: &str,
    rich: bool,
    streaming: bool,
    boundaries: &mut Vec<Boundary>,
) -> Option<Vec<Value>> {
    let mut out = vec![];
    let mut depth = 0usize;
    let mut code = None::<(String, String, usize)>;
    for (ev, range) in Parser::new_ext(
        source,
        Options::ENABLE_TABLES | Options::ENABLE_TASKLISTS | Options::ENABLE_STRIKETHROUGH,
    )
    .into_offset_iter()
    {
        if out.len() > 30000 {
            return None;
        }
        if let Some((lang, body, body_end)) = code.as_mut() {
            match ev {
                Event::Text(s) => {
                    body.push_str(&s);
                    *body_end = range.end;
                }
                Event::End(_) => {
                    let closed = source[*body_end..range.end].contains(['`', '~']);
                    if depth == 0 && closed {
                        if let Some(boundary) = boundaries.last_mut() {
                            boundary.sealed = source[range.end..]
                                .find(['\n', '\r'])
                                .map(|i| range.end + i + 1);
                        }
                    }
                    let colors = if rich || (streaming && closed) {
                        highlight(body, lang)
                    } else {
                        vec![]
                    };
                    // CommonMark also emits End at EOF or the end of a list/quote.
                    // Only a real fence leaves delimiters after the last text event.
                    if matches!(lang.as_str(), "mermaid" | "html") && !closed {
                        out.push(json!(["block", lang, body, colors, false]));
                    } else {
                        out.push(json!(["block", lang, body, colors]));
                    }
                    code = None;
                }
                _ => (),
            }
            continue;
        }
        // One top-level event group becomes one Dart child. Record the
        // original line start so indentation survives a tail-only parse.
        if depth == 0 {
            let start = source[..range.start]
                .rfind(['\n', '\r'])
                .map_or(0, |i| i + 1);
            boundaries.push(Boundary {
                start,
                count: out.len(),
                sealed: None,
            });
        }
        let v = match ev {
            Event::Start(tag) => {
                if depth > 40 {
                    return None;
                }
                if let Tag::CodeBlock(kind) = tag {
                    let lang = match kind {
                        CodeBlockKind::Fenced(s) => {
                            s.split_whitespace().next().unwrap_or("").to_lowercase()
                        }
                        _ => String::new(),
                    };
                    let body_start = source[range.clone()]
                        .find(['\n', '\r'])
                        .map_or(range.end, |i| range.start + i + 1);
                    code = Some((lang, String::new(), body_start));
                    continue;
                }
                depth += 1;
                match tag {
                    Tag::Heading { level, .. } => json!(["+", "heading", level as u8]),
                    Tag::BlockQuote(_) => json!(["+", "quote"]),
                    Tag::List(n) => json!(["+", "list", n]),
                    Tag::Item => json!(["+", "item"]),
                    Tag::Table(_) => json!(["+", "table"]),
                    Tag::TableHead => json!(["+", "head"]),
                    Tag::TableRow => json!(["+", "row"]),
                    Tag::TableCell => json!(["+", "cell"]),
                    Tag::Strong => json!(["+", "strong"]),
                    Tag::Emphasis => json!(["+", "em"]),
                    Tag::Strikethrough => json!(["+", "strike"]),
                    Tag::Link { dest_url, .. } | Tag::Image { dest_url, .. } => {
                        json!(["+", "link", dest_url.as_ref()])
                    }
                    _ => json!(["+", "p"]),
                }
            }
            Event::End(_) => {
                depth = depth.saturating_sub(1);
                json!(["-"])
            }
            Event::Text(s) | Event::Html(s) | Event::InlineHtml(s) => json!(["text", s.as_ref()]),
            Event::Code(s) => json!(["code", s.as_ref()]),
            Event::HardBreak | Event::SoftBreak => json!(["text", "\n"]),
            Event::Rule => json!(["rule"]),
            Event::TaskListMarker(b) => json!(["text", if b { "☑ " } else { "☐ " }]),
            _ => continue,
        };
        out.push(v);
    }
    Some(out)
}
/// # Safety
/// Input points to len readable bytes. Release output once with luma_free.
#[no_mangle]
pub unsafe extern "C" fn luma_markdown(ptr: *const u8, len: usize, rich: u8) -> *mut c_char {
    if ptr.is_null() || len > 1024 * 1024 {
        return std::ptr::null_mut();
    }
    let Ok(s) = std::str::from_utf8(std::slice::from_raw_parts(ptr, len)) else {
        return std::ptr::null_mut();
    };
    CString::new(render(s, rich != 0)).map_or(std::ptr::null_mut(), CString::into_raw)
}
/// # Safety
/// p is a live pointer from luma_markdown.
#[no_mangle]
pub unsafe extern "C" fn luma_free(p: *mut c_char) {
    if !p.is_null() {
        drop(CString::from_raw(p));
    }
}
#[test]
fn preview_fences() {
    fn block(markdown: &str) -> Value {
        let events: Vec<Value> = serde_json::from_str(&render(markdown, false)).unwrap();
        events.into_iter().find(|e| e[0] == "block").unwrap()
    }
    assert_eq!(
        block("```mermaid\nflowchart LR\nA --> B\n"),
        json!(["block", "mermaid", "flowchart LR\nA --> B\n", [], false])
    );
    assert_eq!(block("````html\n<p>\n```")[4], false);
    assert_eq!(block("~~~html")[4], false);
    assert_eq!(block("```html\n    ```")[4], false);
    assert_eq!(block("```html\ntext```")[4], false);
    assert_eq!(block("> ```mermaid\n> graph TD\n\n正文")[4], false);
    for closed in [
        "> ```MERMAID extra\n> graph TD\n> ```",
        "- ~~~html\r\n  <p>\r\n  ~~~~  \r\n",
        "```html\n```",
        "```html\n\n   ```\n\n正文",
        "```rust\nfn main() {}",
    ] {
        assert_eq!(block(closed).as_array().unwrap().len(), 4, "{closed}");
    }
}
#[test]
fn gfm() {
    let s = render(
        "# 标题\n\n- [x] **列表**\n\n|列|\n|--|\n|值|\n\n```rust\nfn main() {}\n```",
        true,
    );
    for key in ["heading", "strong", "table", "☑", "block"] {
        assert!(s.contains(key), "{s}");
    }
    assert!(highlight("fn main() {}", "rust").len() > 1);
    assert!(render("```py\nprint(1)", false).contains("print(1)"));
}
