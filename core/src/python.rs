//! Host the fixed CPython WASI image. Only module code and read-only standard
//! library sources are shared. Each invocation receives a fresh WASM store.
use serde::Deserialize;
use std::{
    collections::BTreeMap,
    ffi::{c_char, CString},
    sync::{Mutex, OnceLock},
    time::{Duration, Instant},
};
use wasmi::{Config, Engine, Linker, Module, Store, TypedResumableCall};
type Files = BTreeMap<String, String>;
#[derive(Deserialize)]
struct Request {
    entry: String,
    files: Files,
    args: Vec<String>,
    stdin: String,
}
mod wasi;
struct Interpreter {
    module: Module,
    library: Files,
}
impl Interpreter {
    fn load() -> Result<Self, String> {
        let inflate = |b: &[u8]| {
            miniz_oxide::inflate::decompress_to_vec_zlib_with_limit(b, 16 << 20)
                .map_err(|_| "bundle".to_owned())
        };
        let engine = Engine::new(Config::default().consume_fuel(true));
        let binary = inflate(include_bytes!("../../vendor/cpython/python.wasm.z"))?;
        let module = Module::new(&engine, &binary[..]).map_err(|e| e.to_string())?;
        drop(binary);
        let library = serde_json::from_slice(&inflate(include_bytes!(
            "../../vendor/cpython/stdlib.json.z"
        ))?)
        .map_err(|e| e.to_string())?;
        Ok(Self { module, library })
    }
}
static RUNNING: Mutex<()> = Mutex::new(());
static PYTHON: OnceLock<Result<Interpreter, String>> = OnceLock::new();

fn run(req: Request) -> Result<String, String> {
    if !req.entry.starts_with("scripts/")
        || !req.entry.ends_with(".py")
        || !req.files.contains_key(&req.entry)
        || req.files.len() > 128
        || req.files.values().any(|s| s.len() > 128 * 1024)
        || req.files.values().map(String::len).sum::<usize>() > 2 << 20
        || req.files.keys().any(|p| {
            p.len() > 512
                || p.contains(['\\', ':', '\0'])
                || !(p.starts_with("scripts/") || p.starts_with("references/"))
                || p.split('/').any(|s| s.is_empty() || s.starts_with('.'))
        })
        || req.args.len() > 64
        || req.args.iter().any(|s| s.contains('\0') || s.len() > 4096)
        || req.stdin.len() > 32768
    {
        return Err("input".into());
    }
    let interpreter = PYTHON
        .get_or_init(Interpreter::load)
        .as_ref()
        .map_err(Clone::clone)?;
    let module = &interpreter.module;
    let engine = module.engine();
    let mut store = Store::new(engine, wasi::Context::new(req, &interpreter.library));
    store.limiter(|s| &mut s.limits);
    let mut linker = Linker::<wasi::Context>::new(engine);
    for item in module.imports() {
        let name = item.name().to_string();
        let ty = item.ty().func().ok_or("unexpected import")?.clone();
        linker
            .func_new(
                "wasi_snapshot_preview1",
                item.name(),
                ty,
                move |mut caller, input, output| {
                    let memory = caller
                        .get_export("memory")
                        .and_then(|e| e.into_memory())
                        .ok_or_else(|| wasmi::Error::new("memory"))?;
                    let (mem, ctx) = memory.data_and_store_mut(&mut caller);
                    let code = ctx.call(&name, mem, input)?;
                    if let Some(status) = output.first_mut() {
                        *status = wasmi::Val::I32(code);
                    }
                    Ok(())
                },
            )
            .map_err(|e| e.to_string())?;
    }
    // Resume in metered slices so a Python loop with no system calls also stops.
    const SLICE: u64 = 50_000_000;
    store.set_fuel(SLICE).map_err(|e| e.to_string())?;
    let instance = linker
        .instantiate_and_start(&mut store, module)
        .map_err(|e| e.to_string())?;
    let start = instance
        .get_typed_func::<(), ()>(&store, "_start")
        .map_err(|e| e.to_string())?;
    let time = Instant::now();
    let mut state = start.call_resumable(&mut store, ());
    let mut slices = 1;
    loop {
        match state {
            Ok(TypedResumableCall::Finished(())) => break,
            Ok(TypedResumableCall::OutOfFuel(next))
                if slices < 1000 && time.elapsed() < Duration::from_secs(8) =>
            {
                slices += 1;
                store.set_fuel(SLICE).map_err(|e| e.to_string())?;
                state = next.resume(&mut store);
            }
            Ok(TypedResumableCall::OutOfFuel(_)) => return Err("limit".into()),
            Ok(TypedResumableCall::HostTrap(t)) if t.host_error().i32_exit_status() == Some(0) => {
                break
            }
            Err(ref e) if e.i32_exit_status() == Some(0) => break,
            _ => {
                return Err(if store.data().overflow {
                    "output"
                } else {
                    "script"
                }
                .into());
            }
        }
    }
    Ok(String::from_utf8_lossy(&store.data().out).into_owned())
}

/// # Safety
/// A non-null pointer must reference len readable bytes. Release once with luma_free.
#[no_mangle]
pub unsafe extern "C" fn luma_skill_python(ptr: *const u8, len: usize) -> *mut c_char {
    if ptr.is_null() || len > 6 << 20 {
        return std::ptr::null_mut();
    }
    let Ok(_guard) = RUNNING.try_lock() else {
        return CString::new(r#"{"error":"busy"}"#).unwrap().into_raw();
    };
    let result = serde_json::from_slice(std::slice::from_raw_parts(ptr, len))
        .map_err(|_| "input".to_owned())
        .and_then(run);
    let json = match result {
        Ok(value) => serde_json::json!({"stdout":value}),
        Err(code) => serde_json::json!({"error":code}),
    };
    CString::new(json.to_string()).map_or(std::ptr::null_mut(), CString::into_raw)
}

#[cfg(test)]
mod tests {
    use super::*;
    fn script(s: &str) -> Request {
        Request {
            entry: "scripts/demo.py".into(),
            files: Files::from([
                ("scripts/demo.py".into(), s.into()),
                ("scripts/helper.py".into(), "n=7".into()),
                ("references/sample.txt".into(), "abc".into()),
            ]),
            args: vec!["42".into()],
            stdin: "hello".into(),
        }
    }
    #[test]
    fn python_script() {
        let result=run(script("import json, argparse, helper, sys, csv, re\nfrom pathlib import Path\nprint(json.loads(sys.argv[1])*helper.n, input(), Path('references/sample.txt').read_text())"));
        assert_eq!(result, Ok("294 hello abc\n".into()));
    }
    #[test]
    fn isolated() {
        assert_eq!(
            run(script(
                "import os\nprint(os.getenv('HOME'),os.path.exists('/etc/passwd'))"
            )),
            Ok("None False\n".into())
        );
        for s in [
            "open('out','w')",
            "import socket; socket.socket()",
            "print('x'*40000)",
            "while True: pass",
        ] {
            assert!(run(script(s)).is_err());
        }
    }
}
