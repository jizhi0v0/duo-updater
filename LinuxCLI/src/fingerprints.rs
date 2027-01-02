//! Opt-in inventory of release bytes. Nothing here determines the installer or an update.
pub mod observations;

use crate::line;
use anyhow::{Context, Result, ensure};
use rustix::fs::{CWD, Mode, OFlags, openat};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::{
    collections::{BTreeMap, HashSet},
    env,
    ffi::OsString,
    fs::{self, File, Metadata, OpenOptions},
    io::{self, Read, Write},
    os::{
        fd::{AsFd, AsRawFd},
        unix::fs::{MetadataExt, OpenOptionsExt},
    },
    path::{Path, PathBuf},
};

// Field order is the lexicographic order used by the exporter and the Mac client.
#[derive(Deserialize, Serialize, PartialEq)]
struct Entry {
    arch: String,
    name: String,
    publisher: String,
    sha256: String,
    size: u64,
    version: String,
}

#[derive(Deserialize, Serialize)]
struct Index {
    entries: Vec<Entry>,
    revision: u32,
    schema: u32,
}

fn sha256(bytes: &[u8]) -> String {
    format!("{:x}", Sha256::digest(bytes))
}

fn checked(data: &[u8], digest: &str) -> Option<Index> {
    if digest != sha256(data) {
        return None;
    }
    // Reject positional arrays, extra fields and noncanonical encodings.
    let body = data.strip_suffix(b"\n")?;
    if !body
        .iter()
        .all(|&byte| (32..=126).contains(&byte) && byte != b'\\')
    {
        return None;
    }
    let index: Index = serde_json::from_slice(body).ok()?;
    if serde_json::to_vec(&index).ok()? != body {
        return None;
    }
    let mut hashes = HashSet::new();
    let valid = index.schema == 1
        && index.revision > 0
        && !index.entries.is_empty()
        && index.entries.iter().all(|e| {
            !e.name.is_empty()
                && !e.version.is_empty()
                && !e.publisher.is_empty()
                && matches!(e.arch.as_str(), "x86_64" | "aarch64")
                && (64..=512 * 1024 * 1024).contains(&e.size)
                && hashes.insert(&e.sha256)
                && e.sha256.len() == 64
                && e.sha256
                    .bytes()
                    .all(|c| c.is_ascii_digit() || (b'a'..=b'f').contains(&c))
        });
    valid.then_some(index)
}

// Pin directory components and entries without opening devices, FIFOs or symlink targets.
fn pin(parent: impl AsFd, path: &Path, directory: bool) -> io::Result<File> {
    // std::fs::OpenOptions masks out O_ACCMODE, which includes O_PATH on musl.
    let mut flags = OFlags::PATH | OFlags::NOFOLLOW | OFlags::CLOEXEC;
    if directory {
        flags |= OFlags::DIRECTORY;
    }
    Ok(openat(parent, path, flags, Mode::empty())?.into())
}

fn pinned(file: &File) -> PathBuf {
    PathBuf::from(format!("/proc/self/fd/{}", file.as_raw_fd()))
}

#[derive(Clone, Copy, PartialEq)]
struct Snapshot {
    id: (u64, u64),
    size: u64,
    mode: u32,
    changed: (i64, i64),
    modified: (i64, i64),
}

fn snapshot(m: &Metadata) -> Snapshot {
    Snapshot {
        id: (m.dev(), m.ino()),
        size: m.len(),
        mode: m.mode(),
        changed: (m.ctime(), m.ctime_nsec()),
        modified: (m.mtime(), m.mtime_nsec()),
    }
}

impl Index {
    fn candidates(&self, header: &[u8; 64], size: u64) -> impl Iterator<Item = &Entry> {
        let arch =
            if &header[..7] == b"\x7fELF\x02\x01\x01" && matches!(&header[16..18], [2 | 3, 0]) {
                match &header[18..20] {
                    [62, 0] => "x86_64",
                    [183, 0] => "aarch64",
                    _ => "",
                }
            } else {
                ""
            };
        self.entries
            .iter()
            .filter(move |e| e.arch == arch && e.size == size)
    }

    fn identify(&self, handle: &File, size: u64, remaining: &mut u64) -> Result<Option<&Entry>> {
        if !self.entries.iter().any(|entry| entry.size == size) {
            return Ok(None);
        }
        let mut file = match OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_NONBLOCK)
            .open(pinned(handle))
        {
            Ok(file) => file,
            Err(e) if e.kind() == io::ErrorKind::PermissionDenied => return Ok(None),
            Err(e) => return Err(e.into()),
        };
        let mut header = [0; 64];
        file.read_exact(&mut header)?;
        let mut candidates = self.candidates(&header, size).peekable();
        if candidates.peek().is_none() {
            return Ok(None);
        }
        *remaining = remaining
            .checked_sub(size)
            .context("fingerprint read limit exceeded")?;
        let mut digest = Sha256::new();
        digest.update(header);
        let rest = io::copy(&mut file.take(size - 64 + 1), &mut digest)?;
        ensure!(rest == size - 64, "file size changed during fingerprinting");
        let hash = format!("{:x}", digest.finalize());
        Ok(candidates.find(|e| e.sha256 == hash))
    }
}

#[derive(Default)]
struct Inventory {
    rows: Vec<Value>,
    unmatched: usize,
}

fn bin_directory(home: &Path) -> Result<Option<File>> {
    ensure!(home.is_absolute(), "expected an absolute home directory");
    let mut directory = pin(CWD, Path::new("/"), true)?;
    for component in home.iter().skip(1) {
        ensure!(component != "..", "unexpected parent in home directory");
        directory = pin(&directory, Path::new(component), true)?;
    }
    for name in [".local", "bin"] {
        directory = match pin(&directory, Path::new(name), true) {
            Ok(d) => d,
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
            Err(e) => return Err(e.into()),
        }
    }
    Ok(Some(directory))
}

#[derive(PartialEq)]
struct Candidates {
    directory: (u64, u64),
    files: BTreeMap<OsString, Snapshot>,
}

impl Candidates {
    fn collect(directory: &File, prior: Option<&Self>) -> Result<Self> {
        let dir = directory.metadata()?;
        let mut files = BTreeMap::new();
        for (n, item) in fs::read_dir(pinned(directory))?.enumerate() {
            ensure!(n < 4096, "too many directory entries");
            let name = item?.file_name();
            let handle = match pin(directory, Path::new(&name), false) {
                Ok(handle) => handle,
                // An editor can rename a temporary file between readdir and open.
                // Retry the final listing once, never for an original executable.
                Err(error)
                    if error.kind() == io::ErrorKind::NotFound
                        && prior.is_some_and(|p| !p.files.contains_key(&name)) =>
                {
                    return Self::collect(directory, None);
                }
                Err(error) => return Err(error.into()),
            };
            let meta = handle.metadata()?;
            let candidate = (meta.is_file() && meta.mode() & 0o111 != 0).then(|| snapshot(&meta));
            // Never discard a change already observed if a later unrelated entry vanishes.
            if let Some(expected) = prior {
                ensure!(
                    candidate.as_ref() == expected.files.get(&name),
                    "executable changed"
                );
            }
            if let Some(candidate) = candidate {
                ensure!(
                    files.insert(name, candidate).is_none(),
                    "duplicate directory entry"
                );
            }
        }
        Ok(Self {
            directory: (dir.dev(), dir.ino()),
            files,
        })
    }

    fn copies(&self) -> impl Iterator<Item = (&OsString, &Snapshot)> {
        let mut seen = HashSet::new();
        self.files
            .iter()
            .filter(move |(_, file)| seen.insert(file.id))
    }

    fn identify<'a>(
        &self,
        directory: &File,
        index: &'a Index,
        remaining: &mut u64,
    ) -> Result<Vec<Option<&'a Entry>>> {
        let mut releases = Vec::new();
        for (name, expected) in self.copies() {
            let handle = pin(directory, Path::new(name), false)?;
            ensure!(
                snapshot(&handle.metadata()?) == *expected,
                "file changed before fingerprinting"
            );
            let release = index.identify(&handle, expected.size, remaining)?;
            ensure!(
                snapshot(&handle.metadata()?) == *expected,
                "file changed during fingerprinting"
            );
            releases.push(release);
        }
        Ok(releases)
    }

    fn recheck(&self, home: &Path) -> Result<()> {
        let current = bin_directory(home)?.context("missing executable directory")?;
        ensure!(
            *self == Self::collect(&current, Some(self))?,
            "executable directory changed"
        );
        // The directory itself can be replaced while collecting or retrying.
        // A matching listing on an old descriptor cannot verify the current path.
        let end = bin_directory(home)?.context("missing executable directory")?;
        let meta = end.metadata()?;
        ensure!(
            self.directory == (meta.dev(), meta.ino()),
            "executable directory replaced"
        );
        Ok(())
    }
}

fn scan(home: &Path, index: &Index) -> Result<Inventory> {
    let mut inventory = Inventory::default();
    let Some(directory) = bin_directory(home)? else {
        ensure!(
            bin_directory(home)?.is_none(),
            "executable directory appeared"
        );
        return Ok(inventory);
    };
    let candidates = Candidates::collect(&directory, None)?;
    let mut remaining = 2_u64 << 30;
    let first = candidates.identify(&directory, index, &mut remaining)?;
    // An existing writable mapping may not change the timestamps. Repeat the
    // content check within the same I/O budget, then resolve the full path again.
    ensure!(
        first == candidates.identify(&directory, index, &mut remaining)?,
        "release identity changed during fingerprinting"
    );
    candidates.recheck(home)?;
    for ((_, file), matched) in candidates.copies().zip(first) {
        let Some(entry) = matched else {
            inventory.unmatched += 1;
            continue;
        };
        let (dev, ino) = file.id;
        // Stable per copy across a refresh. No paths, raw filesystem IDs or unknown digests on the wire.
        let id = sha256(format!("{dev}:{ino}:{}", entry.sha256).as_bytes());
        inventory.rows.push(json!({
            "entryID": id, "name": entry.name, "installedVersion": entry.version,
            "architecture": entry.arch, "size": entry.size, "sha256": entry.sha256,
            "publisher": entry.publisher, "installation": "unknown"
        }));
    }
    inventory
        .rows
        .sort_by(|a, b| a["entryID"].as_str().cmp(&b["entryID"].as_str()));
    Ok(inventory)
}

fn write(mut out: impl Write, home: &Path, state: &str, index: &Index) -> Result<()> {
    let inventory = scan(home, index)?;
    line(
        &mut out,
        &json!({
            "schemaVersion": 3, "platform":"linux", "source":"fingerprints", "command":"list",
            "rowCount":inventory.rows.len(), "unmatched":inventory.unmatched,
            "indexState":state, "indexRevision":index.revision
        }),
    )?;
    for row in inventory.rows {
        line(&mut out, &row)?;
    }
    out.flush()?;
    Ok(())
}

// The calling client verifies the local snapshot before sending a single
// public index. The digest binds this invocation to those exact bytes.
pub fn from_stream(input: impl Read, out: impl Write, slot: &str, digest: &str) -> Result<()> {
    let home = env::var_os("HOME").context("missing home directory")?;
    let index = streamed_index(input, digest)?;
    write(out, Path::new(&home), slot, &index)
}

fn streamed_index(input: impl Read, digest: &str) -> Result<Index> {
    const LIMIT: u64 = 8 << 20;
    let mut bytes = Vec::new();
    input.take(LIMIT + 1).read_to_end(&mut bytes)?;
    ensure!(bytes.len() as u64 <= LIMIT, "oversized fingerprint index");
    checked(&bytes, digest).context("invalid fingerprint index")
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::{PermissionsExt, symlink};

    pub(super) fn elf(machine: u8, tail: &[u8]) -> Vec<u8> {
        let mut bytes = vec![0; 64];
        bytes[..7].copy_from_slice(b"\x7fELF\x02\x01\x01");
        bytes[16] = 3;
        bytes[18] = machine;
        bytes.extend(tail);
        bytes
    }

    pub(super) fn entry(arch: &str, data: &[u8], version: &str) -> Value {
        json!({"name":"Example CLI", "version":version, "publisher":"example/tool",
               "arch":arch, "size":data.len(), "sha256":sha256(data)})
    }

    pub(super) fn index(revision: u32, entries: &[Value]) -> (Vec<u8>, String) {
        let mut data =
            serde_json::to_vec(&json!({"schema":1,"revision":revision,"entries":entries})).unwrap();
        data.push(b'\n');
        let sum = sha256(&data);
        (data, sum)
    }

    pub(super) fn put(home: &Path, name: &str, bytes: &[u8]) -> PathBuf {
        let dir = home.join(".local/bin");
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join(name);
        fs::write(&path, bytes).unwrap();
        fs::set_permissions(&path, fs::Permissions::from_mode(0o755)).unwrap();
        path
    }

    #[test]
    fn streamed_index_checks_bytes_and_ambiguity() {
        let item = entry("aarch64", &elf(183, b"sample"), "1");
        let (data, sum) = index(4, std::slice::from_ref(&item));
        assert_eq!(streamed_index(&data[..], &sum).unwrap().revision, 4);
        assert!(streamed_index(&data[..], "bad").is_err());
        let row = json!([
            item["arch"],
            item["name"],
            item["publisher"],
            item["sha256"],
            item["size"],
            item["version"]
        ]);
        let (arrays, hash) = index(4, &[row]);
        assert!(streamed_index(&arrays[..], &hash).is_err());
        let (bad, digest) = index(4, &[item.clone(), item]);
        assert!(streamed_index(&bad[..], &digest).is_err());
        assert!(streamed_index(io::repeat(0), "bad").is_err());
    }

    #[test]
    fn directory_symlinks_fail_without_publishing_a_list() {
        let root = tempfile::tempdir().unwrap();
        let home = root.path().join("scope/home");
        put(&home, "file", b"other");
        symlink("scope", root.path().join("alias")).unwrap();
        let mut out = vec![];
        let (data, sum) = index(2, &[entry("x86_64", &elf(62, b"fixture"), "1")]);
        let index = checked(&data, &sum).unwrap();
        let linked = root.path().join("alias/home");
        assert!(write(&mut out, &linked, "current", &index).is_err());
        assert!(out.is_empty());
        assert_eq!(scan(&home, &index).unwrap().unmatched, 1);
        fs::rename(home.join(".local/bin"), home.join("other")).unwrap();
        symlink("../other", home.join(".local/bin")).unwrap();
        assert!(scan(&home, &index).is_err());
    }

    #[test]
    fn shared_list_fixture_uses_program_bytes_not_the_name() {
        let home = tempfile::tempdir().unwrap();
        let root = home.path();
        let program = elf(62, b"fixture");
        let item = put(root, "renamed", &program);
        put(root, "example", &elf(62, b"fixturf"));
        put(root, "helper", b"#!/bin/sh\nexit 1\n");
        fs::hard_link(&item, item.with_file_name("alias")).unwrap();
        symlink(&item, item.with_file_name("link")).unwrap();
        assert!(
            pin(CWD, &item.with_file_name("link"), false)
                .unwrap()
                .metadata()
                .unwrap()
                .is_symlink()
        );
        let fd = pin(CWD, &item, false).unwrap();
        assert!(rustix::fs::fcntl_getfl(&fd).unwrap().contains(OFlags::PATH));
        let ignored = put(root, "nonexec", &program);
        fs::set_permissions(ignored, fs::Permissions::from_mode(0o644)).unwrap();
        fs::create_dir(item.with_file_name("nested")).unwrap();
        put(root, "nested/other", &program);
        let (data, sum) = index(2, &[entry("x86_64", &program, "1.2.3")]);
        let mut out = vec![];
        write(&mut out, root, "current", &checked(&data, &sum).unwrap()).unwrap();
        let wire = String::from_utf8(out).unwrap();
        let row: Value = serde_json::from_str(wire.lines().nth(1).unwrap()).unwrap();
        let id = row["entryID"].as_str().unwrap();
        assert_eq!(id.len(), 64);
        assert_eq!(
            wire.replace(id, &"a".repeat(64)),
            include_str!("../tests/fixtures/v3/fingerprints.ndjson")
        );
        assert_eq!(fs::read(&item).unwrap(), program);
    }

    #[test]
    fn final_listing_rejects_an_observed_change_before_retry() {
        let home = tempfile::tempdir().unwrap();
        let file = put(home.path(), "original", b"one");
        let directory = bin_directory(home.path()).unwrap().unwrap();
        let prior = Candidates::collect(&directory, None).unwrap();
        let extra = put(home.path(), "extra", b"two");
        // Collection itself must fail, even before the full-set comparison.
        assert!(Candidates::collect(&directory, Some(&prior)).is_err());
        fs::remove_file(extra).unwrap();
        assert!(prior.recheck(home.path()).is_ok());
        fs::set_permissions(file, fs::Permissions::from_mode(0o644)).unwrap();
        assert!(Candidates::collect(&directory, Some(&prior)).is_err());
    }

    #[test]
    fn recheck_requires_the_same_directory_and_executable_set() {
        let home = tempfile::tempdir().unwrap();
        let root = home.path();
        let tool = put(root, "tool", b"one");
        let directory = bin_directory(root).unwrap().unwrap();
        let picked = Candidates::collect(&directory, None).unwrap();
        fs::write(tool.with_file_name("notes"), b"unrelated").unwrap();
        picked.recheck(root).unwrap();
        put(root, "second", b"two");
        assert!(picked.recheck(root).is_err());
        let picked = Candidates::collect(&directory, None).unwrap();
        let bin = tool.parent().unwrap();
        fs::rename(bin, root.join("old")).unwrap();
        put(root, "tool", b"one");
        put(root, "second", b"two");
        assert!(picked.recheck(root).is_err());
        let current = bin_directory(root).unwrap().unwrap();
        let picked = Candidates::collect(&current, None).unwrap();
        let replacement = put(root, "new", b"one");
        fs::rename(replacement, tool).unwrap();
        assert!(picked.recheck(root).is_err());
    }

    #[test]
    fn both_reads_share_the_same_hash_budget() {
        let home = tempfile::tempdir().unwrap();
        let bytes = elf(183, b"selected");
        put(home.path(), "tool", &bytes);
        let (raw, digest) = index(2, &[entry("aarch64", &bytes, "1.0.0")]);
        let index = checked(&raw, &digest).unwrap();
        let directory = bin_directory(home.path()).unwrap().unwrap();
        let candidates = Candidates::collect(&directory, None).unwrap();
        let mut budget = bytes.len() as u64 * 2 - 1;
        assert!(
            candidates
                .identify(&directory, &index, &mut budget)
                .unwrap()[0]
                .is_some()
        );
        assert!(
            candidates
                .identify(&directory, &index, &mut budget)
                .is_err()
        );
    }

    #[test]
    fn size_and_elf_architecture_filter_before_hashing() {
        let home = tempfile::tempdir().unwrap();
        let data = elf(183, b"input");
        let file = pin(CWD, &put(home.path(), "tool", &data), false).unwrap();
        for (arch, size, hashed) in [
            ("x86_64", 69, false),
            ("aarch64", 70, false),
            ("aarch64", 69, true),
        ] {
            let mut candidate = entry(arch, &data, "1.0.0");
            candidate["size"] = json!(size);
            let (raw, sum) = index(1, &[candidate]);
            let idx = checked(&raw, &sum).unwrap();
            let mut budget = 69;
            assert_eq!(
                idx.identify(&file, 69, &mut budget).unwrap().is_some(),
                hashed
            );
            assert_eq!(budget, if hashed { 0 } else { 69 });
        }
    }
}
