//! The configured protocol selects both endpoints and the AIMux binding.
//! Credential values, base URLs and incoming requests never enter this module.
use serde_json::{json, Value};
use std::ffi::{c_char, CString};

const MAX_PROTOCOL: usize = 32;
const MAX_MODEL: usize = 64 * 1024;

fn binding(package: &str, method: &str, path: &str, header: &str, model: Option<&str>) -> Value {
    json!({
        "package": package,
        "method": method,
        "path": path,
        "localPath": format!("/v1{path}"),
        "header": header,
        "prefix": if header == "authorization" { "Bearer " } else { "" },
        "modelId": model,
    })
}

fn gemini_id(input: &[u8]) -> Option<&str> {
    let id = input.strip_prefix(b"models/").unwrap_or(input);
    let (first, rest) = id.split_first()?;
    if !first.is_ascii_alphanumeric()
        || !rest
            .iter()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'.' | b'-'))
    {
        return None;
    }
    std::str::from_utf8(id).ok()
}

fn route(protocol: &[u8], model: &[u8]) -> Value {
    match protocol {
        b"chat" => binding(
            "openai_compatible",
            "chat",
            "/chat/completions",
            "authorization",
            None,
        ),
        b"responses" => binding("openai", "responses", "/responses", "authorization", None),
        b"anthropic" => binding("anthropic", "messages", "/messages", "x-api-key", None),
        b"gemini" => {
            let Some(id) = gemini_id(model) else {
                return json!({"error": "model"});
            };
            binding(
                "google",
                "languageModel",
                &format!("/models/{id}:streamGenerateContent?alt=sse"),
                "x-goog-api-key",
                Some(id),
            )
        }
        _ => json!({"error": "protocol"}),
    }
}

/// # Safety
/// Non-null inputs address their stated number of readable UTF-8 bytes for this
/// call. The caller releases each non-null JSON result once with luma_free.
#[no_mangle]
pub unsafe extern "C" fn luma_api_route_v1(
    protocol: *const u8,
    protocol_len: usize,
    model: *const u8,
    model_len: usize,
) -> *mut c_char {
    let protocol = if protocol.is_null() || protocol_len > MAX_PROTOCOL {
        &[]
    } else {
        std::slice::from_raw_parts(protocol, protocol_len)
    };
    let model = if model.is_null() || model_len > MAX_MODEL {
        &[]
    } else {
        std::slice::from_raw_parts(model, model_len)
    };
    CString::new(route(protocol, model).to_string()).map_or(std::ptr::null_mut(), CString::into_raw)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CStr;

    fn read(ptr: *mut c_char) -> Value {
        assert!(!ptr.is_null());
        unsafe {
            let data = serde_json::from_slice(CStr::from_ptr(ptr).to_bytes());
            crate::markdown::luma_free(ptr);
            data.unwrap()
        }
    }

    #[test]
    fn invalid_input_never_yields_a_partial_route() {
        let null = std::ptr::null();
        unsafe {
            assert_eq!(
                read(luma_api_route_v1(null, 0, null, 0)),
                json!({"error": "protocol"})
            );
            let name = b"gemini";
            assert_eq!(
                read(luma_api_route_v1(name.as_ptr(), name.len(), null, 0)),
                json!({"error": "model"})
            );
            for model in [&[0xff][..], b"a\0b", &vec![b'a'; MAX_MODEL + 1]] {
                assert_eq!(
                    read(luma_api_route_v1(
                        name.as_ptr(),
                        name.len(),
                        model.as_ptr(),
                        model.len()
                    )),
                    json!({"error": "model"})
                );
            }
        }
    }

    #[test]
    fn only_one_ascii_segment_can_enter_the_model_path() {
        for b in u8::MIN..=u8::MAX {
            let alnum = b.is_ascii_alphanumeric();
            assert_eq!(gemini_id(&[b]).is_some(), alnum);
            assert_eq!(
                gemini_id(&[b'a', b]).is_some(),
                alnum || b"_.-".contains(&b)
            );
        }
        assert_eq!(gemini_id(b"models/Model_1.2-3"), Some("Model_1.2-3"));
        assert_eq!(gemini_id(b"models/models/name"), None);
    }
}
