//! Atomic profile and Rollout storage. Unused operation numbers stay reserved.
use serde::de::{value::MapAccessDeserializer, MapAccess, Visitor};
use serde::{Deserialize, Deserializer};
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
    replace(root, stem, "json", data)
}

fn replace(root: &Path, stem: &str, extension: &str, data: &[u8]) -> Result<()> {
    let path = root.join(format!("{stem}.{extension}"));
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

fn journal_name(name: &str) -> bool {
    if name == "session_index" {
        return true;
    }
    let Some(rest) = name.strip_prefix("rollout-") else {
        return false;
    };
    rest.len() == 56
        && rest.bytes().enumerate().all(|(i, b)| match i {
            4 | 7 | 13 | 16 | 19 | 28 | 33 | 38 | 43 => b == b'-',
            10 => b == b'T',
            0..=18 => b.is_ascii_digit(),
            _ => b.is_ascii_digit() || matches!(b, b'a'..=b'f'),
        })
}

fn run(op: u8, root: &Path, name: &str, data: &[u8]) -> Result<Vec<u8>> {
    let valid = match op {
        0 | 1 => valid_name(name),
        8 => name.is_empty() && !data.is_empty(),
        11 => journal_name(name),
        _ => false,
    };
    if !valid || (!matches!(op, 1 | 8 | 11) && !data.is_empty()) {
        return Err(Error::Invalid);
    }
    let mut root_meta = optional(fs::symlink_metadata(root))?;
    if root_meta.is_none() && matches!(op, 1 | 11) {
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
        8 => migrate_profiles(root, data)?,
        11 => replace(root, stem, "jsonl", data)?,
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

    #[test]
    fn rollout_replacement_is_scoped_to_journals() {
        let v = Vault::new();
        for name in [
            "../session_index",
            "config",
            "rollout-1",
            "session_index.jsonl",
        ] {
            assert_eq!(v.call(11, name, b"{}"), Err(2));
        }
        let name = "rollout-2026-12-25T00-00-00-01234567-0123-4567-abcd-0123456789ab";
        v.call(11, name, b"old").unwrap();
        v.call(11, name, b"new").unwrap();
        assert_eq!(fs::read(v.0.join(format!("{name}.jsonl"))).unwrap(), b"new");
        let blocker = v.0.join("session_index.jsonl");
        fs::create_dir(&blocker).unwrap();
        assert_eq!(v.call(11, "session_index", b"[]"), Err(3));
        assert!(blocker.is_dir());
    }

    #[cfg(unix)]
    #[test]
    fn links_are_excluded_from_reads_and_replacements() {
        let v = Vault::new();
        fs::create_dir(&v.0).unwrap();
        let outside = v.0.parent().unwrap().join("separate.json");
        fs::write(&outside, b"unchanged").unwrap();
        for name in ["theme.json", "session_index.jsonl"] {
            std::os::unix::fs::symlink(&outside, v.0.join(name)).unwrap();
        }
        assert_eq!(v.call(0, "theme", b""), Err(3));
        assert_eq!(v.call(1, "theme", b"new"), Err(3));
        assert_eq!(v.call(11, "session_index", b"new"), Err(3));
        assert_eq!(fs::read(outside).unwrap(), b"unchanged");
    }

    #[test]
    fn directories_never_stand_in_for_regular_files() {
        let v = Vault::new();
        let directory = v.0.join("theme.json");
        fs::create_dir_all(&directory).unwrap();
        assert_eq!(v.call(0, "theme", b""), Err(3));
        assert_eq!(v.call(1, "theme", b"{}"), Err(3));
        assert!(directory.is_dir());
    }
}
