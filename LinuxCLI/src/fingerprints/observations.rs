//! Schema 4. Resolve launchers against one pinned listing, never by opening a target path.
//! The request and all derived identities live for one invocation only.
use super::*;
use std::collections::BTreeSet;
use std::ffi::OsStr;
use std::io::{BufRead, BufReader};
use std::os::unix::ffi::{OsStrExt, OsStringExt};
use std::path::Component;

const LIMIT: usize = 4096;
const BUDGET: u64 = 2 << 30;
type FileID = (u64, u64);

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Request {
    #[serde(rename = "scanID")]
    scan: String,
    #[serde(rename = "scopeSalt")]
    salt: String,
    #[serde(rename = "priorRoot")]
    root: Option<String>,
    objects: Vec<String>,
    entries: Vec<String>,
    bindings: Option<Bindings>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Bindings {
    selection: Option<Challenge>,
    objects: Vec<Challenge>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Challenge {
    token: String,
    salt: String,
}

impl Challenge {
    fn valid_for(&self, targets: &[String]) -> bool {
        valid(&self.salt) && targets.binary_search(&self.token).is_ok()
    }

    fn proof(&self, digest: &str) -> String {
        sha256(format!("duo-bound-v1\0{}\0{digest}", self.salt).as_bytes())
    }
}

fn valid(s: &str) -> bool {
    s.len() == 64
        && s.bytes()
            .all(|c| c.is_ascii_digit() || (b'a'..=b'f').contains(&c))
}

impl Request {
    fn read(input: &mut impl BufRead) -> Result<Self> {
        let mut bytes = Vec::new();
        // Two bounded lists and, at most, one private challenge per object.
        input.take(2 << 20).read_until(b'\n', &mut bytes)?;
        ensure!(
            bytes.last() == Some(&b'\n') && bytes.first() == Some(&b'{'),
            "invalid observation request"
        );
        let mut request: Self = serde_json::from_slice(&bytes)
            .ok()
            .context("invalid observation request")?;
        ensure!(
            valid(&request.scan)
                && valid(&request.salt)
                && request.root.as_deref().is_none_or(valid),
            "invalid observation scope"
        );
        for tokens in [&mut request.objects, &mut request.entries] {
            tokens.sort_unstable();
            ensure!(
                tokens.len() <= LIMIT
                    && tokens.iter().all(|t| valid(t))
                    && tokens.windows(2).all(|p| p[0] != p[1]),
                "invalid observation targets"
            );
        }
        if let Some(bindings) = &mut request.bindings {
            bindings
                .objects
                .sort_unstable_by(|a, b| a.token.cmp(&b.token));
            ensure!(
                match &bindings.selection {
                    Some(choice) =>
                        bindings.objects.is_empty()
                            && request.objects.is_empty()
                            && request.entries.len() == 1
                            && choice.valid_for(&request.entries),
                    None =>
                        !bindings.objects.is_empty()
                            && bindings.objects.len() <= LIMIT
                            && bindings
                                .objects
                                .iter()
                                .all(|c| c.valid_for(&request.objects))
                            && bindings
                                .objects
                                .windows(2)
                                .all(|p| p[0].token != p[1].token),
                },
                "invalid binding targets"
            );
        }
        Ok(request)
    }

    // First selection follows exactly one entry. Subsequent challenges follow
    // only that object, even if a replacement reuses the original name.
    fn challenge(&self, object: &str, entry: &str) -> Option<&Challenge> {
        let bindings = self.bindings.as_ref()?;
        if let Some(choice) = &bindings.selection {
            return (choice.token == entry).then_some(choice);
        }
        bindings
            .objects
            .binary_search_by(|c| c.token.as_str().cmp(object))
            .ok()
            .map(|i| &bindings.objects[i])
    }

    fn token(&self, domain: &str, value: &[u8]) -> String {
        let mut hash = Sha256::new();
        hash.update(format!("duo-cli-v1\0{domain}\0{}\0", self.salt));
        hash.update(value);
        format!("{:x}", hash.finalize())
    }

    fn identity(&self, domain: &str, (dev, ino): FileID) -> String {
        self.token(domain, format!("{dev}:{ino}").as_bytes())
    }
}

#[derive(Clone, Copy, Debug, Ord, PartialOrd, Eq, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
enum Issue {
    RootUnavailable,
    RootChanged,
    EntryLimit,
    HashLimit,
    Unstable,
    OutOfScope,
    Unavailable,
    Unreadable,
}

type Observed<T> = std::result::Result<T, Issue>;

#[derive(PartialEq)]
struct Node {
    stamp: Snapshot,
    target: Option<PathBuf>,
}

#[derive(PartialEq)]
struct Listing {
    root: Snapshot,
    nodes: BTreeMap<OsString, Node>,
}

impl Listing {
    fn read(dir: &File) -> Observed<Self> {
        let root = snapshot(&dir.metadata().map_err(|_| Issue::RootUnavailable)?);
        let mut nodes = BTreeMap::new();
        for (n, entry) in fs::read_dir(pinned(dir))
            .map_err(|_| Issue::RootUnavailable)?
            .enumerate()
        {
            if n >= LIMIT {
                return Err(Issue::EntryLimit);
            }
            let name = entry.map_err(|_| Issue::Unstable)?.file_name();
            let handle = pin(dir, Path::new(&name), false).map_err(|_| Issue::Unstable)?;
            let meta = handle.metadata().map_err(|_| Issue::Unstable)?;
            let target = if meta.is_symlink() {
                let raw =
                    rustix::fs::readlinkat(&handle, "", Vec::new()).map_err(|_| Issue::Unstable)?;
                Some(PathBuf::from(OsString::from_vec(raw.into_bytes())))
            } else {
                None
            };
            let node = Node {
                stamp: snapshot(&meta),
                target,
            };
            if nodes.insert(name, node).is_some() {
                return Err(Issue::Unstable);
            }
        }
        if snapshot(&dir.metadata().map_err(|_| Issue::Unstable)?) != root {
            return Err(Issue::Unstable);
        }
        Ok(Self { root, nodes })
    }

    fn recheck(&self, home: &Path) -> Observed<()> {
        let current = directory(home)?;
        if Self::read(&current)? != *self
            || snapshot(&directory(home)?.metadata().map_err(|_| Issue::Unstable)?) != self.root
        {
            return Err(Issue::Unstable);
        }
        Ok(())
    }

    fn resolve<'a>(&'a self, root: &Path, name: &'a OsStr) -> Observed<(&'a OsStr, Snapshot)> {
        let mut seen = HashSet::new();
        let mut current = name;
        loop {
            let node = self.nodes.get(current).ok_or(Issue::Unavailable)?;
            let Some(path) = &node.target else {
                return if node.stamp.mode & libc::S_IFMT == libc::S_IFREG {
                    Ok((current, node.stamp))
                } else {
                    Err(Issue::Unavailable)
                };
            };
            if seen.len() >= 8 || !seen.insert(current) {
                return Err(Issue::Unavailable);
            }
            let raw = path.as_os_str().as_bytes();
            let path = if path.is_absolute() {
                path.strip_prefix(root).map_err(|_| Issue::OutOfScope)?
            } else {
                path
            };
            // Path::components normalizes a trailing slash or "/.". Neither can launch a file.
            if raw.ends_with(b"/") || raw.ends_with(b"/.") {
                return Err(Issue::Unavailable);
            }
            let mut parts = path.components().filter(|p| *p != Component::CurDir);
            match (parts.next(), parts.next()) {
                (Some(Component::Normal(child)), None) => current = child,
                _ => return Err(Issue::OutOfScope),
            }
        }
    }
}

fn directory(home: &Path) -> Observed<File> {
    bin_directory(home)
        .ok()
        .flatten()
        .ok_or(Issue::RootUnavailable)
}

struct Entrance {
    token: String,
    kind: &'static str,
}

struct Object<'a> {
    name: &'a OsStr,
    stamp: Snapshot,
    token: String,
    entries: Vec<Entrance>,
    tracked: bool,
}

#[derive(PartialEq)]
struct Evidence {
    digest: String,
    artifact: Option<String>,
}

impl Object<'_> {
    // Reserve both reads up front. Only a selected entry or a previously observed
    // object can be read past the public catalog's size and ELF filters.
    fn fingerprint(
        &self,
        dir: &File,
        index: &Index,
        budget: &mut u64,
        targeted: bool,
    ) -> Observed<Option<Evidence>> {
        let size = self.stamp.size;
        if targeted && size == 0 {
            return Err(Issue::Unreadable);
        }
        if !targeted && !index.entries.iter().any(|e| e.size == size) {
            return Ok(None);
        }
        let handle = pin(dir, Path::new(self.name), false).map_err(|_| Issue::Unstable)?;
        let check = || {
            if snapshot(&handle.metadata().map_err(|_| Issue::Unstable)?) == self.stamp {
                Ok(())
            } else {
                Err(Issue::Unstable)
            }
        };
        check()?;
        let mut file = OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_NONBLOCK)
            .open(pinned(&handle))
            .map_err(|_| Issue::Unreadable)?;
        let mut header = [0; 64];
        let count = size.min(64) as usize;
        file.read_exact(&mut header[..count])
            .map_err(|_| Issue::Unstable)?;
        if !targeted && index.candidates(&header, size).next().is_none() {
            return Ok(None);
        }
        *budget = budget.checked_sub(size).ok_or(Issue::HashLimit)?;
        let mut hash = Sha256::new();
        hash.update(&header[..count]);
        let rest = size - count as u64;
        if io::copy(&mut file.take(rest + 1), &mut hash).map_err(|_| Issue::Unreadable)? != rest {
            return Err(Issue::Unstable);
        }
        check()?;
        let digest = format!("{:x}", hash.finalize());
        let artifact = index
            .candidates(&header, size)
            .find(|e| e.sha256 == digest)
            .map(|_| sha256(format!("duo-artifact-v1\0{digest}").as_bytes()));
        Ok(Some(Evidence { digest, artifact }))
    }
}

#[derive(Default)]
struct Report {
    root: Option<String>,
    issues: BTreeSet<Issue>,
    rows: Vec<Value>,
    unmatched: usize,
}

fn scan(home: &Path, request: &Request, index: &Index, budget: u64) -> Observed<Report> {
    let Some(dir) = bin_directory(home).map_err(|_| Issue::RootUnavailable)? else {
        // No optional bin directory is normal for a fresh account. Without a
        // pinned root we can neither confirm old targets nor issue a root token.
        if !request.objects.is_empty() || !request.entries.is_empty() {
            return Err(Issue::RootUnavailable);
        }
        return match bin_directory(home) {
            Ok(None) => Ok(Report::default()),
            _ => Err(Issue::Unstable),
        };
    };
    let listing = Listing::read(&dir)?;
    let root = request.identity("directory", listing.root.id);
    let same_root = request.root.as_ref().is_none_or(|v| *v == root);
    let mut report = Report {
        root: Some(root),
        ..Report::default()
    };
    if !same_root {
        report.issues.insert(Issue::RootChanged);
    }
    let mut objects = BTreeMap::new();
    let mut absent_objects: BTreeSet<_> = request.objects.iter().collect();
    let mut absent_entries: BTreeSet<_> = request.entries.iter().collect();
    let scope = home.join(".local/bin");
    let mut regular = HashSet::new();
    for (name, node) in &listing.nodes {
        let entry = request.token("userBin", name.as_bytes());
        let selected = same_root && absent_entries.remove(&entry);
        let (target, stamp) = match listing.resolve(&scope, name) {
            Ok(pair) => pair,
            Err(reason) => {
                if selected || node.target.is_some() {
                    report.issues.insert(reason);
                }
                if selected {
                    report
                        .rows
                        .push(json!({"entryToken":entry, "observation":reason}));
                }
                continue;
            }
        };
        let token = request.identity("object", stamp.id);
        let tracked = same_root && request.objects.binary_search(&token).is_ok();
        if tracked {
            absent_objects.remove(&token);
        }
        if stamp.mode & 0o111 == 0 {
            if selected || tracked || node.target.is_some() {
                report.issues.insert(Issue::Unavailable);
            }
            if selected || tracked {
                report.rows.push(
                    json!({"entryToken":entry, "objectToken":token, "observation":"unavailable"}),
                );
            }
            continue;
        }
        let kind = if node.target.is_some() {
            "symlink"
        } else if regular.insert(stamp.id) {
            "regular"
        } else {
            "hardLink"
        };
        let object = objects.entry(stamp.id).or_insert_with(|| Object {
            name: target,
            stamp,
            token,
            entries: Vec::new(),
            tracked,
        });
        if object.stamp != stamp {
            return Err(Issue::Unstable);
        }
        object.entries.push(Entrance { token: entry, kind });
    }

    // Two passes over all distinct objects also cover writes via existing mappings.
    // Split the budget evenly so each admitted object gets a second read.
    let read = || {
        let mut remaining = budget / 2;
        objects
            .values()
            .map(|object| {
                let selected = object.tracked
                    || (same_root
                        && object
                            .entries
                            .iter()
                            .any(|entry| request.entries.binary_search(&entry.token).is_ok()));
                object.fingerprint(&dir, index, &mut remaining, selected)
            })
            .collect::<Vec<_>>()
    };
    let first = read();
    let second = read();
    listing.recheck(home)?;
    for ((object, a), b) in objects.values().zip(first).zip(second) {
        let outcome = if a == b { a } else { Err(Issue::Unstable) };
        let matched = outcome
            .as_ref()
            .ok()
            .and_then(|s| s.as_ref())
            .and_then(|e| e.artifact.as_ref());
        if matched.is_none() {
            report.unmatched += 1;
        }
        if let Err(issue) = &outcome {
            report.issues.insert(*issue);
        }
        for entry in &object.entries {
            if matched.is_none()
                && !object.tracked
                && (!same_root || request.entries.binary_search(&entry.token).is_err())
            {
                continue;
            }
            let mut row =
                json!({"entryToken":entry.token,"objectToken":object.token,"linkKind":entry.kind});
            if let Some(artifact) = matched {
                row["artifactID"] = json!(artifact);
                row["observation"] = json!("matched");
            } else {
                if let (Some(choice), Ok(Some(evidence))) =
                    (request.challenge(&object.token, &entry.token), &outcome)
                {
                    row["contentToken"] = json!(choice.proof(&evidence.digest));
                }
                row["observation"] = match outcome {
                    Err(issue) => json!(issue),
                    Ok(_) => json!("changed"),
                };
            }
            report.rows.push(row);
        }
    }
    // A first lookup can find a target, but absence needs the previous
    // directory's identity even when this listing is otherwise complete.
    if request.root.is_none()
        && report.issues.is_empty()
        && (!absent_objects.is_empty() || !absent_entries.is_empty())
    {
        report.issues.insert(Issue::Unavailable);
    }
    if report.issues.is_empty() {
        for object in absent_objects {
            report
                .rows
                .push(json!({"objectToken":object,"observation":"missing"}));
        }
        for entry in absent_entries {
            report
                .rows
                .push(json!({"entryToken":entry,"observation":"missing"}));
        }
    }
    report
        .rows
        .sort_by(|a, b| a["entryToken"].as_str().cmp(&b["entryToken"].as_str()));
    Ok(report)
}

pub fn from_stream(input: impl Read, mut out: impl Write, digest: &str) -> Result<()> {
    let mut input = BufReader::new(input);
    let request = Request::read(&mut input)?;
    let index = streamed_index(input, digest)?;
    let home = env::var_os("HOME").context("missing home directory")?;
    let report = scan(Path::new(&home), &request, &index, BUDGET).unwrap_or_else(|issue| Report {
        issues: BTreeSet::from([issue]),
        ..Report::default()
    });
    let state = if report.issues.is_empty() {
        "complete"
    } else if report.root.is_none() {
        "failed"
    } else {
        "partial"
    };
    let mut coverage = json!({"scope":"userBin", "state":state, "reasons":report.issues});
    if let Some(root) = report.root {
        coverage["rootToken"] = json!(root);
    }
    line(
        &mut out,
        &json!({
            "schemaVersion":4,"platform":"linux","source":"fingerprints","command":"list",
            "scanID":request.scan,"catalogRevision":index.revision,"catalogDigest":digest,"coverage":coverage,
            "rowCount":report.rows.len(),"unmatched":report.unmatched
        }),
    )?;
    for row in report.rows {
        line(&mut out, &row)?;
    }
    out.flush()?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::super::tests::{elf, entry, index, put};
    use super::*;
    use std::os::unix::fs::symlink;

    fn request() -> Request {
        Request {
            scan: "b".repeat(64),
            salt: "c".repeat(64),
            root: None,
            entries: Vec::new(),
            objects: Vec::new(),
            bindings: None,
        }
    }

    #[test]
    fn targeted_rechecks_share_budget_and_cannot_override_elf_identity() {
        let temp = tempfile::tempdir().unwrap();
        let home = temp.path();
        let bytes = elf(183, b"arm");
        let len = bytes.len() as u64;
        let (data, sum) = index(4, &[entry("x86_64", &bytes, "1")]);
        let catalog = streamed_index(&data[..], &sum).unwrap();
        put(home, "test", &bytes);
        let mut request = request();
        let report = scan(home, &request, &catalog, 0).unwrap();
        assert!(report.issues.is_empty() && report.rows.is_empty() && report.unmatched == 1);
        request.entries = vec![request.token("userBin", b"test")];
        let limited = scan(home, &request, &catalog, 2 * len - 1).unwrap();
        assert!(limited.issues.contains(&Issue::HashLimit));
        assert_eq!(limited.rows[0]["observation"], "hashLimit");
        let read = scan(home, &request, &catalog, 2 * len).unwrap();
        assert_eq!(read.rows[0]["observation"], "changed");
        assert!(read.issues.is_empty());
    }

    #[test]
    fn late_entry_changes_and_replaced_roots_invalidate_absence() {
        let temp = tempfile::tempdir().unwrap();
        let home = temp.path();
        let p = put(home, "test", b"executable");
        let dir = directory(home).unwrap();
        let before = Listing::read(&dir).unwrap();
        fs::rename(&p, p.with_file_name("renamed")).unwrap();
        assert_eq!(before.recheck(home), Err(Issue::Unstable));
        let before = Listing::read(&dir).unwrap();
        fs::rename(p.parent().unwrap(), home.join("other")).unwrap();
        put(home, "renamed", b"executable");
        assert_eq!(before.recheck(home), Err(Issue::Unstable));
    }

    #[test]
    fn resolve_only_direct_children_with_bounded_hops_and_raw_names() {
        let temp = tempfile::tempdir().unwrap();
        let home = temp.path();
        let path = put(home, "tool", b"executable");
        let root = path.parent().unwrap();
        let raw = OsStr::from_bytes(b"a\xff");
        fs::rename(&path, root.join(raw)).unwrap();
        symlink(raw, root.join("1")).unwrap();
        for i in 2..=9 {
            symlink((i - 1).to_string(), root.join(i.to_string())).unwrap();
        }
        symlink("a/b", root.join("nested")).unwrap();
        let listing = Listing::read(&directory(home).unwrap()).unwrap();
        assert_eq!(listing.resolve(root, OsStr::new("8")).unwrap().0, raw);
        assert_eq!(
            listing.resolve(root, OsStr::new("9")).err(),
            Some(Issue::Unavailable)
        );
        assert_eq!(
            listing.resolve(root, OsStr::new("nested")).err(),
            Some(Issue::OutOfScope)
        );
    }
}
