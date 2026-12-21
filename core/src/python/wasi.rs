//! Capability-free WASI preview 1 adapter for the bundled wasm32 CPython.
//! Only immutable in-memory files exist. No host directory or inherited handles.
use super::{Files, Request};
use std::collections::{BTreeMap, BTreeSet};
use std::time::{Instant, SystemTime, UNIX_EPOCH};
use wasmi::{Error, StoreLimits, StoreLimitsBuilder, Val};

const BADF: i32 = 8;
const NOENT: i32 = 44;
const NOSYS: i32 = 52;
const DENIED: i32 = 76;
const DIR: u8 = 3;
const FILE: u8 = 4;
const MAX_OUTPUT: usize = 32768;

type Result<T> = std::result::Result<T, i32>;
fn slice(mem: &[u8], p: usize, n: usize) -> Result<&[u8]> {
    mem.get(p..).and_then(|m| m.get(..n)).ok_or(21)
}
fn write(mem: &mut [u8], p: usize, bytes: &[u8]) -> Result<()> {
    mem.get_mut(p..)
        .and_then(|s| s.get_mut(..bytes.len()))
        .ok_or(21)?
        .copy_from_slice(bytes);
    Ok(())
}
fn get(mem: &[u8], p: usize) -> Result<usize> {
    Ok(u32::from_le_bytes(slice(mem, p, 4)?.try_into().map_err(|_| 21)?) as usize)
}
fn put(mem: &mut [u8], p: usize, value: usize) -> Result<()> {
    write(mem, p, &(value as u32).to_le_bytes())
}
fn strings(mem: &mut [u8], list: &[String], p: usize, mut data: usize, sizes: bool) -> Result<()> {
    if sizes {
        put(mem, p, list.len())?;
        return put(mem, data, list.iter().map(|s| s.len() + 1).sum());
    }
    for (i, s) in list.iter().enumerate() {
        put(mem, p + 4 * i, data)?;
        write(mem, data, s.as_bytes())?;
        data += s.len();
        write(mem, data, &[0])?;
        data += 1;
    }
    Ok(())
}

pub struct Context {
    pub limits: StoreLimits,
    pub out: Vec<u8>,
    pub err: Vec<u8>,
    files: Files,
    library: &'static Files,
    fds: BTreeMap<usize, (String, usize)>,
    args: Vec<String>,
    stdin: String,
    start: Instant,
    pub overflow: bool,
}
impl Context {
    pub fn new(req: Request, library: &'static Files) -> Self {
        let mut args = vec![
            "python".into(),
            "-B".into(),
            "-S".into(),
            "-X".into(),
            "utf8".into(),
            format!("/{}", req.entry),
        ];
        args.extend(req.args);
        Self {
            limits: StoreLimitsBuilder::new().memory_size(64 << 20).build(),
            args,
            files: req.files,
            library,
            stdin: req.stdin,
            fds: BTreeMap::from([(0, (String::new(), 0)), (3, (String::new(), 0))]),
            out: Vec::new(),
            err: Vec::new(),
            start: Instant::now(),
            overflow: false,
        }
    }
    fn file(&self, name: &str) -> Option<&str> {
        self.files
            .get(name)
            .or_else(|| self.library.get(name))
            .map(String::as_str)
    }
    fn kind(&self, path: &str) -> Result<u8> {
        if path.is_empty() {
            return Ok(DIR);
        }
        if self.file(path).is_some() {
            return Ok(FILE);
        }
        let prefix = format!("{path}/");
        if self
            .library
            .keys()
            .chain(self.files.keys())
            .any(|n| n.starts_with(&prefix))
        {
            Ok(DIR)
        } else {
            Err(NOENT)
        }
    }
    fn path(&self, fd: usize, raw: &[u8]) -> Result<String> {
        if raw.len() > 2048 || fd < 3 {
            return Err(DENIED);
        }
        let mut name = self.fds.get(&fd).ok_or(BADF)?.0.clone();
        for s in std::str::from_utf8(raw).map_err(|_| NOENT)?.split('/') {
            match s {
                "" | "." => continue,
                ".." => return Err(DENIED),
                _ => {
                    if !name.is_empty() {
                        name.push('/')
                    }
                    name.push_str(s);
                }
            }
        }
        if name.len() > 2048 {
            return Err(DENIED);
        }
        Ok(name)
    }
    fn stat(&self, mem: &mut [u8], p: usize, path: &str) -> Result<()> {
        let kind = self.kind(path)?;
        write(mem, p, &[0; 64])?;
        write(mem, p + 16, &[kind])?;
        put(mem, p + 24, 1)?;
        put(mem, p + 32, self.file(path).map_or(0, str::len))
    }
    fn readdir(
        &self,
        fd: usize,
        mem: &mut [u8],
        p: usize,
        size: usize,
        skip: usize,
        end: usize,
    ) -> Result<()> {
        let name = &self.fds.get(&fd).ok_or(BADF)?.0;
        let prefix = if name.is_empty() {
            String::new()
        } else {
            format!("{name}/")
        };
        let names = self
            .library
            .keys()
            .chain(self.files.keys())
            .filter_map(|n| n.strip_prefix(&prefix)?.split('/').next())
            .collect::<BTreeSet<_>>();
        let mut buf = Vec::new();
        for (i, n) in names.into_iter().enumerate().skip(skip) {
            if buf.len() >= size {
                break;
            }
            buf.extend_from_slice(&((i + 1) as u64).to_le_bytes());
            buf.extend_from_slice(&((i + 1) as u64).to_le_bytes());
            buf.extend_from_slice(&(n.len() as u32).to_le_bytes());
            buf.extend_from_slice(&[
                if self.file(&format!("{prefix}{n}")).is_some() {
                    FILE
                } else {
                    DIR
                },
                0,
                0,
                0,
            ]);
            buf.extend_from_slice(n.as_bytes());
        }
        buf.truncate(size);
        write(mem, p, &buf)?;
        put(mem, end, buf.len())
    }
    fn io(
        &mut self,
        fd: usize,
        mem: &mut [u8],
        p: usize,
        count: usize,
        end: usize,
        writing: bool,
    ) -> Result<()> {
        if count > 1024 {
            return Err(28);
        }
        slice(mem, p, count * 8)?;
        let mut total = 0;
        for i in 0..count {
            let addr = get(mem, p + i * 8)?;
            let len = get(mem, p + i * 8 + 4)?;
            if writing {
                if !matches!(fd, 1 | 2) {
                    return Err(DENIED);
                }
                if len > MAX_OUTPUT - self.out.len() - self.err.len() {
                    self.overflow = true;
                    return Err(27);
                }
                let output = if fd == 1 {
                    &mut self.out
                } else {
                    &mut self.err
                };
                output.extend_from_slice(slice(mem, addr, len)?);
                total += len;
            } else {
                let (name, pos) = self.fds.get(&fd).ok_or(BADF)?;
                let contents = if fd == 0 {
                    &self.stdin
                } else {
                    self.file(name).ok_or(BADF)?
                };
                let data = contents.as_bytes().get(*pos..).unwrap_or_default();
                let n = len.min(data.len());
                write(mem, addr, &data[..n])?;
                self.fds.get_mut(&fd).ok_or(BADF)?.1 += n;
                total += n;
                if n < len {
                    break;
                }
            }
        }
        put(mem, end, total)
    }
    pub fn call(
        &mut self,
        name: &str,
        mem: &mut [u8],
        values: &[Val],
    ) -> std::result::Result<i32, Error> {
        let mut args = [0usize; 9];
        for (i, v) in values.iter().take(9).enumerate() {
            args[i] = v.i32().unwrap_or(0) as u32 as usize;
        }
        let [a, b, c, d, e, _, _, _, j] = args;
        if name == "proc_exit" {
            return Err(Error::i32_exit(a as i32));
        }
        let wide = |i: usize| values.get(i).and_then(Val::i64).unwrap_or(0);
        let result = (|| -> Result<()> {
            match name {
                "args_get" | "args_sizes_get" => {
                    strings(mem, &self.args, a, b, name == "args_sizes_get")
                }
                "environ_get" | "environ_sizes_get" => strings(
                    mem,
                    &["PYTHONHOME=/".into(), "PYTHONPATH=/".into()],
                    a,
                    b,
                    name == "environ_sizes_get",
                ),
                "clock_res_get" => write(mem, b, &1u64.to_le_bytes()),
                "clock_time_get" => {
                    let elapsed = if a == 0 {
                        SystemTime::now()
                            .duration_since(UNIX_EPOCH)
                            .unwrap_or_default()
                    } else {
                        self.start.elapsed()
                    };
                    write(mem, c, &(elapsed.as_nanos() as u64).to_le_bytes())
                }
                "random_get" if b <= 65536 => {
                    getrandom::fill(mem.get_mut(a..).and_then(|m| m.get_mut(..b)).ok_or(21)?)
                        .map_err(|_| 29)
                }
                "fd_prestat_get" if a == 3 => {
                    write(mem, b, &[0; 8])?;
                    put(mem, b + 4, 1)
                }
                "fd_prestat_dir_name" if a == 3 => write(mem, b, b"/"),
                "fd_prestat_get" | "fd_prestat_dir_name" => Err(BADF),
                "fd_fdstat_get" => {
                    let kind = if a < 3 {
                        2
                    } else {
                        self.kind(&self.fds.get(&a).ok_or(BADF)?.0)?
                    };
                    write(mem, b, &[0; 24])?;
                    write(mem, b, &[kind])?;
                    write(mem, b + 8, &[255; 16])
                }
                "fd_filestat_get" if a < 3 => {
                    write(mem, b, &[0; 64])?;
                    write(mem, b + 16, &[2])
                }
                "fd_filestat_get" => self.stat(mem, b, &self.fds.get(&a).ok_or(BADF)?.0),
                "path_filestat_get" => self.stat(mem, e, &self.path(a, slice(mem, c, d)?)?),
                "path_open" => {
                    if e & 9 != 0 || self.fds.len() >= 64 {
                        return Err(DENIED);
                    }
                    let path = self.path(a, slice(mem, c, d)?)?;
                    self.kind(&path)?;
                    let fd = (4..70).find(|f| !self.fds.contains_key(f)).ok_or(33)?;
                    self.fds.insert(fd, (path, 0));
                    put(mem, j, fd)
                }
                "fd_readdir" => self.readdir(a, mem, b, c, wide(3) as usize, e),
                "fd_close" if a >= 4 => {
                    self.fds.remove(&a);
                    Ok(())
                }
                "fd_write" | "fd_read" => self.io(a, mem, b, c, d, name == "fd_write"),
                "fd_tell" | "fd_seek" if a < 3 => Err(70),
                "fd_tell" | "fd_seek" => {
                    let (path, pos) = self.fds.get(&a).ok_or(BADF)?;
                    if name == "fd_tell" {
                        return write(mem, b, &(*pos as u64).to_le_bytes());
                    }
                    let base = match c {
                        0 => 0,
                        1 => *pos,
                        2 => self.file(path).ok_or(BADF)?.len(),
                        _ => return Err(28),
                    };
                    let pos = (base as i64)
                        .checked_add(wide(1))
                        .filter(|v| (0..=i32::MAX as i64).contains(v))
                        .ok_or(28)?;
                    self.fds.get_mut(&a).ok_or(BADF)?.1 = pos as usize;
                    write(mem, d, &pos.to_le_bytes())
                }
                "sched_yield" | "fd_sync" | "fd_datasync" => Ok(()),
                "path_readlink" => Err(28),
                _ => Err(NOSYS),
            }
        })();
        if self.overflow {
            return Err(Error::new("output limit"));
        }
        Ok(result.err().unwrap_or(0))
    }
}
