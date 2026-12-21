//! FileVault v2. Callers own the write queue and all JSON except the index
//! and the two fields needed to authorize removal of an unfinished request.
use serde::de::{value::MapAccessDeserializer, DeserializeOwned, MapAccess, Visitor};
use serde::{Deserialize, Deserializer};
use std::collections::HashSet;
use std::fs::{self, File, Metadata, OpenOptions};
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::{process, ptr, slice, str};

#[repr(C)]
pub struct StorageResult {
    pub bytes: *mut u8,
    pub len: usize,
    pub status: i32,
}

enum Error {
    Missing = 1,
    Invalid = 2,
    Io = 3,
}

type Result<T> = std::result::Result<T, Error>;

impl From<io::Error> for Error {
    fn from(_: io::Error) -> Self {
        Error::Io
    }
}

fn optional<T>(result: io::Result<T>) -> Result<Option<T>> {
    match result {
        Ok(value) => Ok(Some(value)),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(_) => Err(Error::Io),
    }
}

fn is_link(meta: &Metadata) -> bool {
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x400;
        meta.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0
    }
    #[cfg(not(windows))]
    meta.is_symlink()
}

fn regular(meta: &Metadata) -> bool {
    meta.is_file() && !is_link(meta)
}

fn check_file(path: &Path) -> Result<Option<Metadata>> {
    let meta = optional(fs::symlink_metadata(path))?;
    if meta.as_ref().is_some_and(|m| !regular(m)) {
        return Err(Error::Io);
    }
    Ok(meta)
}

fn read(path: &Path) -> Result<Vec<u8>> {
    let mut options = OpenOptions::new();
    options.read(true);
    #[cfg(windows)]
    {
        use std::os::windows::fs::OpenOptionsExt;
        const FILE_FLAG_OPEN_REPARSE_POINT: u32 = 0x00200000;
        options.custom_flags(FILE_FLAG_OPEN_REPARSE_POINT);
    }
    // Check before opening on Unix to avoid blocking on a pipe. Verify the
    // handle too so a concurrent replacement cannot redirect the read.
    #[cfg(unix)]
    let before = check_file(path)?.ok_or(Error::Missing)?;
    let mut file = optional(options.open(path))?.ok_or(Error::Missing)?;
    let meta = file.metadata()?;
    if !regular(&meta) {
        return Err(Error::Io);
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        if (before.dev(), before.ino()) != (meta.dev(), meta.ino()) {
            return Err(Error::Io);
        }
    }
    let mut bytes = Vec::new();
    file.read_to_end(&mut bytes)?;
    Ok(bytes)
}

fn create_temp(root: &Path, stem: &str) -> Result<(PathBuf, File)> {
    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    // A crash can leave a temp behind and PIDs can be reused. Only a
    // collision with a regular file permits trying another exclusive name.
    let base = format!("{stem}.json.{}", process::id());
    for attempt in 0..4 {
        let temp = if attempt == 0 {
            root.join(format!("{base}.tmp"))
        } else {
            let nonce = getrandom::u64().map_err(|_| Error::Io)?;
            root.join(format!("{base}.{nonce:016x}.tmp"))
        };
        match options.open(&temp) {
            Ok(file) => return Ok((temp, file)),
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {
                check_file(&temp)?.ok_or(Error::Io)?;
            }
            Err(_) => return Err(Error::Io),
        }
    }
    Err(Error::Io)
}

fn write(root: &Path, stem: &str, data: &[u8]) -> Result<()> {
    let path = root.join(format!("{stem}.json"));
    check_file(&path)?;
    let (temp, mut file) = create_temp(root, stem)?;
    let result = file.write_all(data).and_then(|_| file.sync_all());
    drop(file);
    if result.and_then(|_| fs::rename(&temp, path)).is_err() {
        let _ = fs::remove_file(temp);
        return Err(Error::Io);
    }
    Ok(())
}

fn remove(path: &Path) -> Result<()> {
    if check_file(path)?.is_some() {
        optional(fs::remove_file(path))?;
    }
    Ok(())
}

// Only these two fixed names participate in the one-time v2 migration. Dots
// keep both journal entries outside the namespace of public storage keys.
const STAGED: &str = ".luma-staged-config";
const PREVIOUS: &str = ".luma-previous-assistants";

fn recover_profiles(root: &Path) -> Result<()> {
    let stage = root.join(format!("{STAGED}.json"));
    let backup = root.join(format!("{PREVIOUS}.json"));
    let pending = check_file(&stage)?.is_some();
    if let Some(previous) = check_file(&backup)? {
        if pending {
            let roles = root.join("assistants.json");
            if previous.len() == 0 {
                // An empty backup denotes that no assistants file existed.
                remove(&roles)?;
                remove(&backup)?;
            } else {
                check_file(&roles)?;
                fs::rename(&backup, roles)?;
            }
        } else {
            // The config rename committed the pair before cleanup.
            remove(&backup)?;
        }
    }
    if pending {
        remove(&stage)?;
    }
    Ok(())
}

fn migrate_profiles(root: &Path, data: &[u8]) -> Result<()> {
    let mut bodies = data.split(|&b| b == 0);
    let (Some(config), Some(roles), None) = (bodies.next(), bodies.next(), bodies.next()) else {
        return Err(Error::Invalid);
    };
    for body in [config, roles] {
        // Dart validates the full schema. Keep the original, formatted bytes.
        serde_json::from_slice::<Object<serde::de::IgnoredAny>>(body)
            .map_err(|_| Error::Invalid)?;
    }
    let target = root.join("config.json");
    check_file(&target)?;
    let previous = match read(&root.join("assistants.json")) {
        Ok(bytes) if bytes.is_empty() => return Err(Error::Invalid),
        Ok(bytes) => bytes,
        Err(Error::Missing) => vec![],
        Err(error) => return Err(error),
    };
    // Keep the old config in place until the new assistants file is durable.
    // A failed rollback retains its journal for the next read or write.
    write(root, STAGED, config)?;
    let result = (|| -> Result<()> {
        write(root, PREVIOUS, &previous)?;
        write(root, "assistants", roles)?;
        fs::rename(root.join(format!("{STAGED}.json")), target)?;
        Ok(())
    })();
    if result.is_err() {
        recover_profiles(root)?;
    } else {
        // After the commit point, cleanup failure must not report rollback.
        let _ = remove(&root.join(format!("{PREVIOUS}.json")));
    }
    result
}

fn valid_name(name: &str) -> bool {
    #[cfg(windows)]
    if matches!(
        name.to_ascii_uppercase().as_bytes(),
        b"CON"
            | b"AUX"
            | b"PRN"
            | b"NUL"
            | [b'C', b'O', b'M', b'1'..=b'9']
            | [b'L', b'P', b'T', b'1'..=b'9']
    ) {
        return false;
    }
    !name.is_empty()
        && name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-'))
}

fn conversation_id(id: &str) -> bool {
    id.len() == 32 && id.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

fn row_id(id: &str) -> bool {
    !id.is_empty() && id.bytes().all(|b| b.is_ascii_digit())
}

fn scan(root: &Path, prefix: &str, valid: fn(&str) -> bool) -> Result<Vec<String>> {
    let mut ids = Vec::new();
    if let Some(entries) = optional(fs::read_dir(root))? {
        for entry in entries {
            let entry = entry?;
            let filename = entry.file_name();
            let Some(id) = filename
                .to_str()
                .and_then(|s| s.strip_prefix(prefix))
                .and_then(|s| {
                    s.strip_suffix(".json")
                        .filter(|id| valid(id))
                        .or_else(|| (prefix == "trace-" && trace_temp(s)).then_some(s))
                })
            else {
                continue;
            };
            // DirEntry::metadata does not follow links.
            if optional(entry.metadata())?.as_ref().is_some_and(regular) {
                ids.push(id.to_owned());
            }
        }
    }
    Ok(ids)
}

// Derived structs also accept positional arrays by default. Require an
// object for the index, its entries and rows, then let serde skip unrelated
// metadata (including Dart's escaped, unpaired UTF-16 code units).
struct Object<T>(T);

impl<'de, T: Deserialize<'de>> Deserialize<'de> for Object<T> {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> std::result::Result<Self, D::Error> {
        struct ObjectVisitor<T>(std::marker::PhantomData<T>);
        impl<'de, T: Deserialize<'de>> Visitor<'de> for ObjectVisitor<T> {
            type Value = Object<T>;

            fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
                f.write_str("a JSON object")
            }

            fn visit_map<A: MapAccess<'de>>(
                self,
                map: A,
            ) -> std::result::Result<Self::Value, A::Error> {
                T::deserialize(MapAccessDeserializer::new(map)).map(Object)
            }
        }
        deserializer.deserialize_map(ObjectVisitor(std::marker::PhantomData))
    }
}

#[derive(Deserialize)]
struct Index {
    version: f64,
    threads: Vec<Object<Entry>>,
}

#[derive(Deserialize)]
struct Entry {
    id: String,
}

#[derive(Deserialize)]
struct PendingRow {
    id: String,
    state: String,
}

fn json<T: DeserializeOwned>(path: &Path) -> Result<T> {
    let bytes = read(path)?;
    let content = bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&bytes);
    let text = str::from_utf8(content).map_err(|_| Error::Invalid)?;
    let Object(value) = serde_json::from_str(text).map_err(|_| Error::Invalid)?;
    Ok(value)
}

fn ids_json(ids: &[impl serde::Serialize]) -> Result<Vec<u8>> {
    serde_json::to_vec(ids).map_err(|_| Error::Invalid)
}

fn index(root: &Path) -> Result<Vec<u8>> {
    let index: Index = json(&root.join("conversation-index.json"))?;
    if index.version != 2.0 {
        return Err(Error::Invalid);
    }
    let mut ids = Vec::with_capacity(index.threads.len());
    let mut seen = HashSet::with_capacity(index.threads.len());
    for Object(entry) in &index.threads {
        let id = entry.id.as_str();
        if !conversation_id(id) || !seen.insert(id) {
            return Err(Error::Invalid);
        }
        ids.push(id);
    }
    ids_json(&ids)
}

fn delete_pending(root: &Path, id: &str) -> Result<()> {
    let path = root.join(format!("row-{id}.json"));
    match json::<PendingRow>(&path) {
        Err(Error::Missing) => Ok(()),
        Err(error) => Err(error),
        Ok(row) if row.id == id && row.state == "进行中" => remove(&path),
        Ok(_) => Err(Error::Invalid),
    }
}

fn trace_temp(name: &str) -> bool {
    let Some((key, suffix)) = name
        .strip_suffix(".tmp")
        .and_then(|s| s.split_once(".json."))
    else {
        return false;
    };
    let (pid, nonce) = suffix
        .split_once('.')
        .map_or((suffix, None), |(pid, n)| (pid, Some(n)));
    trace_key(key)
        && row_id(pid)
        && pid.len() <= 10
        && nonce.is_none_or(|s| {
            s.len() == 16 && s.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
        })
}

fn trace_name(name: &str) -> bool {
    trace_key(name) || trace_temp(name)
}

fn trace_key(name: &str) -> bool {
    let mut parts = name.split('-');
    matches!(
        (parts.next(), parts.next(), parts.next(), parts.next()),
        (Some(session), Some(time), Some(row), None)
            if conversation_id(session) && row_id(time) && row_id(row)
                && time.len() <= 18 && row.len() <= 19
    )
}

fn run(op: u8, root: &Path, name: &str, data: &[u8]) -> Result<Vec<u8>> {
    let valid = match op {
        0 | 1 => valid_name(name),
        2 | 4 | 5 | 7 | 9 => name.is_empty(),
        10 => trace_name(name),
        8 => name.is_empty() && !data.is_empty(),
        3 => conversation_id(name),
        6 => row_id(name),
        _ => false,
    };
    if !valid || (!matches!(op, 1 | 8) && !data.is_empty()) {
        return Err(Error::Invalid);
    }
    let mut root_meta = optional(fs::symlink_metadata(root))?;
    if root_meta.is_none() && op == 1 {
        fs::create_dir_all(root)?;
        root_meta = Some(fs::symlink_metadata(root)?);
    }
    if root_meta.is_some_and(|meta| !meta.is_dir() || is_link(&meta)) {
        return Err(Error::Io);
    }
    let stem = if name == "gateway" { "config" } else { name };
    static PROFILE_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());
    let _guard = if op == 8 || (matches!(op, 0 | 1) && matches!(stem, "config" | "assistants")) {
        let guard = PROFILE_LOCK.lock().map_err(|_| Error::Io)?;
        recover_profiles(root)?;
        Some(guard)
    } else {
        None
    };
    match op {
        0 => return read(&root.join(format!("{stem}.json"))),
        1 => write(root, stem, data)?,
        2 => return ids_json(&scan(root, "conversation-", conversation_id)?),
        3 => remove(&root.join(format!("conversation-{name}.json")))?,
        4 => {
            let mut ids = scan(root, "row-", row_id)?;
            ids.sort_unstable_by(|a, b| b.cmp(a));
            return ids_json(&ids);
        }
        5 => {
            for id in scan(root, "row-", row_id)? {
                remove(&root.join(format!("row-{id}.json")))?;
            }
        }
        6 => delete_pending(root, name)?,
        7 => return index(root),
        8 => migrate_profiles(root, data)?,
        9 => return ids_json(&scan(root, "trace-", trace_key)?),
        10 => {
            let suffix = if trace_temp(name) { "" } else { ".json" };
            remove(&root.join(format!("trace-{name}{suffix}")))?;
        }
        _ => return Err(Error::Invalid),
    }
    Ok(Vec::new())
}

unsafe fn input<'a>(p: *const u8, len: usize) -> Result<&'a [u8]> {
    if len == 0 {
        Ok(&[])
    } else if p.is_null() || len > isize::MAX as usize {
        Err(Error::Invalid)
    } else {
        Ok(slice::from_raw_parts(p, len))
    }
}

/// # Safety
/// Each nonempty input is readable and immutable for the duration of the
/// call. The root is a trusted, absolute application data directory.
#[no_mangle]
pub unsafe extern "C" fn luma_storage_v1(
    op: u8,
    root: *const u8,
    root_len: usize,
    name: *const u8,
    name_len: usize,
    data: *const u8,
    data_len: usize,
) -> StorageResult {
    let result = (|| {
        let root = str::from_utf8(input(root, root_len)?).map_err(|_| Error::Invalid)?;
        let name = str::from_utf8(input(name, name_len)?).map_err(|_| Error::Invalid)?;
        if !Path::new(root).is_absolute() || root.contains('\0') {
            return Err(Error::Invalid);
        }
        run(op, Path::new(root), name, input(data, data_len)?)
    })();
    match result {
        Ok(bytes) if !bytes.is_empty() => StorageResult {
            len: bytes.len(),
            bytes: Box::into_raw(bytes.into_boxed_slice()).cast(),
            status: 0,
        },
        other => StorageResult {
            bytes: ptr::null_mut(),
            len: 0,
            status: other.err().map_or(0, |error| error as i32),
        },
    }
}

/// # Safety
/// Pass the unchanged pointer and length from one result exactly once.
#[no_mangle]
pub unsafe extern "C" fn luma_storage_free_v1(bytes: *mut u8, len: usize) {
    if !bytes.is_null() {
        drop(Box::from_raw(ptr::slice_from_raw_parts_mut(bytes, len)));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Vault(PathBuf);

    impl Vault {
        fn new() -> Self {
            let path =
                std::env::temp_dir().join(format!("luma-storage-{}", getrandom::u64().unwrap()));
            fs::create_dir(&path).unwrap();
            Self(path.join("会话-v2"))
        }

        fn call(&self, op: u8, name: &str, data: &[u8]) -> std::result::Result<Vec<u8>, i32> {
            let root = self.0.to_str().unwrap();
            unsafe {
                let r = luma_storage_v1(
                    op,
                    root.as_ptr(),
                    root.len(),
                    name.as_ptr(),
                    name.len(),
                    data.as_ptr(),
                    data.len(),
                );
                let bytes = if r.bytes.is_null() {
                    assert_eq!(r.len, 0);
                    Vec::new()
                } else {
                    assert_eq!(r.status, 0);
                    slice::from_raw_parts(r.bytes, r.len).to_vec()
                };
                luma_storage_free_v1(r.bytes, r.len);
                if r.status == 0 {
                    Ok(bytes)
                } else {
                    Err(r.status)
                }
            }
        }
    }

    impl Drop for Vault {
        fn drop(&mut self) {
            let path = self.0.parent().unwrap();
            assert_eq!(path.parent(), Some(std::env::temp_dir().as_path()));
            fs::remove_dir_all(path).unwrap();
        }
    }

    #[test]
    fn trace_scans_never_alias_temp_files_with_json_names() {
        let v = Vault::new();
        fs::create_dir(&v.0).unwrap();
        let temp = "0123456789abcdef0123456789abcdef-1712345600000-123.json.42.tmp";
        let unrelated = v.0.join(format!("trace-{temp}.json"));
        fs::write(&unrelated, b"{}").unwrap();
        assert_eq!(v.call(9, "", b"").unwrap(), b"[]");
        fs::write(v.0.join(format!("trace-{temp}")), b"").unwrap();
        assert_eq!(
            v.call(9, "", b"").unwrap(),
            format!(r#"["{temp}"]"#).as_bytes()
        );
        v.call(10, temp, b"").unwrap();
        assert!(unrelated.exists());
        assert_eq!(v.call(9, "", b"").unwrap(), b"[]");
    }

    #[test]
    fn trace_listing_and_removal_are_scoped_to_real_request_names() {
        let v = Vault::new();
        let key = "0123456789abcdef0123456789abcdef-1712345600000-123";
        for name in [
            format!("trace-{key}"),
            "trace-other".into(),
            "row-123".into(),
        ] {
            v.call(1, &name, b"{}").unwrap();
        }
        assert_eq!(
            v.call(9, "", b"").unwrap(),
            format!(r#"["{key}"]"#).as_bytes()
        );
        for invalid in ["", "other", "../config", "row-123"] {
            assert_eq!(v.call(10, invalid, b""), Err(2));
        }
        assert!(v.call(10, key, b"").is_ok());
        assert_eq!(v.call(9, "", b"").unwrap(), b"[]");
        assert!(v.call(0, "row-123", b"").is_ok());
        assert!(v.call(0, "trace-other", b"").is_ok());
    }

    #[test]
    fn migration_updates_only_configuration_and_assistants_together() {
        let v = Vault::new();
        let pair = b"{\"items\":[]}\0{\"profiles\":[]}";
        assert_eq!(v.call(8, "row-1", pair), Err(2));
        assert_eq!(v.call(8, "", b"{}\0[]"), Err(2));
        v.call(1, "gateway", b"old").unwrap();
        assert_eq!(v.call(8, "", pair), Ok(vec![]));
        assert_eq!(v.call(0, "gateway", b"").unwrap(), br#"{"items":[]}"#);
        assert_eq!(v.call(0, "assistants", b"").unwrap(), br#"{"profiles":[]}"#);
        assert_eq!(fs::read_dir(&v.0).unwrap().count(), 2);
    }

    #[cfg(windows)]
    #[test]
    fn migration_rolls_back_when_replacing_config_fails_and_retries() {
        use std::os::windows::fs::OpenOptionsExt;
        let v = Vault::new();
        v.call(1, "gateway", b"old config").unwrap();
        v.call(1, "assistants", b"old roles").unwrap();
        let lock = OpenOptions::new()
            .read(true)
            .share_mode(1)
            .open(v.0.join("config.json"))
            .unwrap();
        assert_eq!(v.call(8, "", b"{}\0{}"), Err(3));
        assert_eq!(fs::read(v.0.join("config.json")).unwrap(), b"old config");
        assert_eq!(fs::read(v.0.join("assistants.json")).unwrap(), b"old roles");
        drop(lock);
        v.call(8, "", b"{}\0{}").unwrap();
        assert_eq!(v.call(0, "assistants", b"").unwrap(), b"{}");
    }

    #[test]
    fn migration_recovers_after_interruption_before_or_after_config_rename() {
        let v = Vault::new();
        v.call(1, "gateway", b"old").unwrap();
        v.call(1, "assistants", b"new").unwrap();
        let backup = v.0.join(".luma-previous-assistants.json");
        fs::write(&backup, b"old").unwrap();
        fs::write(v.0.join(".luma-staged-config.json"), b"new").unwrap();
        assert_eq!(v.call(0, "assistants", b"").unwrap(), b"old");
        assert_eq!(v.call(0, "gateway", b"").unwrap(), b"old");
        fs::write(&backup, b"obsolete").unwrap();
        assert_eq!(v.call(0, "assistants", b"").unwrap(), b"old");
        assert_eq!(fs::read_dir(&v.0).unwrap().count(), 2);
    }

    #[test]
    fn an_unowned_temp_survives_without_blocking_subsequent_saves() {
        let v = Vault::new();
        assert_eq!(v.call(0, "gateway", b""), Err(1));
        let original = "{\n  \"label\": \"合成\"\n}\n".as_bytes();
        v.call(1, "gateway", original).unwrap();
        assert_eq!(fs::read(v.0.join("config.json")).unwrap(), original);
        let blocker = v.0.join(format!("config.json.{}.tmp", process::id()));
        fs::write(&blocker, b"stale").unwrap();
        v.call(1, "gateway", b"new").unwrap();
        assert_eq!(fs::read(&blocker).unwrap(), b"stale");
        assert_eq!(v.call(0, "gateway", b"").unwrap(), b"new");
        v.call(1, "gateway", b"new\0raw").unwrap();
        assert_eq!(v.call(0, "gateway", b"").unwrap(), b"new\0raw");
        assert_eq!(fs::read(&blocker).unwrap(), b"stale");
        assert_eq!(fs::read_dir(&v.0).unwrap().count(), 2);
    }

    #[test]
    fn a_directory_blocking_the_temp_still_reports_io_failure() {
        let v = Vault::new();
        v.call(1, "theme", b"old").unwrap();
        let blocker = v.0.join(format!("theme.json.{}.tmp", process::id()));
        fs::create_dir(&blocker).unwrap();
        assert_eq!(v.call(1, "theme", b"new"), Err(3));
        assert_eq!(v.call(0, "theme", b"").unwrap(), b"old");
        fs::remove_dir(blocker).unwrap();
        assert_eq!(fs::read_dir(&v.0).unwrap().count(), 1);
    }

    #[cfg(windows)]
    #[test]
    fn failed_rename_cleans_only_the_new_temp() {
        use std::os::windows::fs::OpenOptionsExt;
        let v = Vault::new();
        v.call(1, "theme", b"before").unwrap();
        let lock = OpenOptions::new()
            .read(true)
            .share_mode(1)
            .open(v.0.join("theme.json"))
            .unwrap();
        assert_eq!(v.call(1, "theme", b"after"), Err(3));
        drop(lock);
        assert_eq!(fs::read_dir(&v.0).unwrap().count(), 1);
        assert_eq!(v.call(0, "theme", b"").unwrap(), b"before");
        v.call(1, "theme", b"after").unwrap();
    }

    #[test]
    fn rejects_untrusted_inputs_without_creating_a_directory() {
        let v = Vault::new();
        for name in [
            "../history",
            "..\\test",
            "C:/data",
            "a\0b",
            "a b",
            "config.json",
            "主题",
            "",
        ] {
            assert_eq!(v.call(1, name, b"{}"), Err(2));
        }
        for (op, name) in [
            (3, "index"),
            (3, ""),
            (6, "a"),
            (6, ""),
            (5, "row-1"),
            (8, ""),
        ] {
            assert_eq!(v.call(op, name, b""), Err(2));
        }
        assert_eq!(v.call(5, "", b"{}"), Err(2));
        let null = ptr::null();
        let root = v.0.to_str().unwrap();
        unsafe {
            for r in [
                luma_storage_v1(2, null, 1, null, 0, null, 0),
                luma_storage_v1(2, b".".as_ptr(), 1, null, 0, null, 0),
                luma_storage_v1(1, root.as_ptr(), root.len(), b"\xff".as_ptr(), 1, null, 0),
                luma_storage_v1(1, root.as_ptr(), root.len(), b"a".as_ptr(), 1, null, 1),
            ] {
                assert_eq!(r.status, 2);
                assert!(r.bytes.is_null() && r.len == 0);
            }
        }
        assert!(!v.0.exists());
    }

    #[cfg(unix)]
    #[test]
    fn links_are_excluded_from_reads_writes_scans_and_deletions() {
        use std::os::unix::fs::symlink;
        let v = Vault::new();
        fs::create_dir(&v.0).unwrap();
        let outside = v.0.parent().unwrap().join("separate.json");
        let row = v.0.join("row-1.json");
        let pending = r#"{"id":"1","state":"进行中"}"#.as_bytes();
        fs::write(&outside, pending).unwrap();
        symlink(&outside, &row).unwrap();
        assert_eq!(v.call(4, "", b"").unwrap(), b"[]");
        assert_eq!(v.call(0, "row-1", b""), Err(3));
        assert_eq!(v.call(1, "row-1", b"new"), Err(3));
        assert_eq!(v.call(6, "1", b""), Err(3));
        v.call(5, "", b"").unwrap();
        assert!(row.is_symlink());
        assert_eq!(fs::read(&outside).unwrap(), pending);
    }

    #[test]
    fn directories_never_stand_in_for_regular_files() {
        let v = Vault::new();
        let name = format!("conversation-{}", "f".repeat(32));
        let directory = v.0.join(format!("{name}.json"));
        fs::create_dir_all(&directory).unwrap();
        assert_eq!(v.call(2, "", b"").unwrap(), b"[]");
        assert_eq!(v.call(0, &name, b""), Err(3));
        assert_eq!(v.call(1, &name, b"{}"), Err(3));
        assert_eq!(v.call(3, &"f".repeat(32), b""), Err(3));
        assert!(directory.is_dir());
    }

    #[test]
    fn only_matching_pending_rows_can_be_revoked() {
        let v = Vault::new();
        assert_eq!(v.call(6, "10", b""), Ok(vec![]));
        for bad in [
            r#"{"id":"10","state":"成功"}"#,
            r#"{"id":"11","state":"进行中"}"#,
            r#"["10","进行中"]"#,
            r#"{"id":"11","id":"10","state":"进行中"}"#,
            r#"{"id":"10","state":"成功","state":"进行中"}"#,
            r#"{"id":"10","state":"成功","st\u0061te":"进行中"}"#,
            r#"{"id":"10","state":"进行中","label":"\u12zz"}"#,
            "null",
            "{",
        ] {
            v.call(1, "row-10", bad.as_bytes()).unwrap();
            assert_eq!(v.call(6, "10", b""), Err(2));
            assert_eq!(fs::read(v.0.join("row-10.json")).unwrap(), bad.as_bytes());
        }
        v.call(1, "row-10", r#"{"id":"10","state":"进行中"}"#.as_bytes())
            .unwrap();
        v.call(6, "10", b"").unwrap();
        assert!(!v.0.join("row-10.json").exists());
    }

    #[test]
    fn escaped_surrogates_in_index_metadata_preserve_membership() {
        let v = Vault::new();
        let index = br#"{"version":2.0,"threads":[{"title":"cut\ud83d","id":"0123456789abcdef0123456789abcdef"}],"extra":{"draft":"\udfff"}}"#;
        v.call(1, "conversation-index", index).unwrap();
        assert_eq!(
            v.call(7, "", b"").unwrap(),
            br#"["0123456789abcdef0123456789abcdef"]"#
        );
    }

    #[test]
    fn escaped_surrogates_in_unused_row_fields_allow_revocation() {
        let v = Vault::new();
        let pending = r#"{"id":"10","state":"进行中","label":"cut\ud83d"}"#;
        v.call(1, "row-10", pending.as_bytes()).unwrap();
        v.call(6, "10", b"").unwrap();
        assert!(!v.0.join("row-10.json").exists());
    }

    #[test]
    fn index_preserves_order_and_rejects_partial_or_duplicate_ids() {
        let v = Vault::new();
        let a = "a".repeat(32);
        let b = "b".repeat(32);
        assert_eq!(v.call(7, "", b""), Err(1));
        let index = serde_json::json!({"version":2,"threads":[{"id":b,"title":"标题"},{"id":a}]});
        v.call(
            1,
            "conversation-index",
            &serde_json::to_vec(&index).unwrap(),
        )
        .unwrap();
        assert_eq!(
            v.call(7, "", b"").unwrap(),
            serde_json::to_vec(&[&b, &a]).unwrap()
        );
        v.call(
            1,
            "conversation-index",
            b"\xef\xbb\xbf{\"version\":2.0,\"threads\":[]}",
        )
        .unwrap();
        assert_eq!(v.call(7, "", b"").unwrap(), b"[]");
        for bad in [
            serde_json::json!([2, []]),
            serde_json::json!({"version":1,"threads":[]}),
            serde_json::json!({"version":2,"threads":[[a]]}),
            serde_json::json!({"version":2,"threads":[{"id":a},{"id":a}]}),
            serde_json::json!({"version":2,"threads":[{"id":a},{"id":b.to_uppercase()}]}),
            serde_json::json!({"version":2,"threads":[{"id":a},null]}),
        ] {
            v.call(1, "conversation-index", &serde_json::to_vec(&bad).unwrap())
                .unwrap();
            assert_eq!(v.call(7, "", b""), Err(2));
        }
    }

    #[test]
    fn scans_and_removals_stay_within_their_file_family() {
        let v = Vault::new();
        assert_eq!(v.call(4, "", b"").unwrap(), b"[]");
        assert!(!v.0.exists());
        fs::create_dir(&v.0).unwrap();
        let id = "0".repeat(32);
        let thread = format!("conversation-{id}.json");
        for file in [
            "row-9.json",
            "row-010.json",
            "row-10.json",
            &thread,
            "row-.json",
            "row-1.json.tmp",
            "conversation-index.json",
            "history.json",
            "conversation-f.json",
        ] {
            fs::write(v.0.join(file), b"{}").unwrap();
        }
        fs::create_dir(v.0.join("row-2.json")).unwrap();
        assert_eq!(v.call(4, "", b"").unwrap(), br#"["9","10","010"]"#);
        v.call(5, "", b"").unwrap();
        assert_eq!(
            v.call(2, "", b"").unwrap(),
            serde_json::to_vec(&[&id]).unwrap()
        );
        assert_eq!(v.call(3, "index", b""), Err(2));
        v.call(3, &id, b"").unwrap();
        v.call(3, &id, b"").unwrap();
        assert_eq!(fs::read_dir(&v.0).unwrap().count(), 6);
    }
}
