use crate::{APT_OPTIONS, apt_text, indexes, run_tool, tool_text};
use anyhow::{Context, Result, anyhow, bail, ensure};
use chrono::{DateTime, Utc};
use serde::Serialize;
use std::{
    collections::{BTreeMap, BTreeSet},
    fmt, fs, io,
    os::unix::{ffi::OsStrExt, fs::MetadataExt},
    path::{Path, PathBuf},
};

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Package {
    #[serde(flatten)]
    pub id: PackageId,
    pub installed_version: String,
    pub held: bool,
}

#[derive(Debug, Ord, PartialOrd, Eq, PartialEq, Serialize)]
pub struct PackageId {
    name: String,
    architecture: String,
}

impl fmt::Display for PackageId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}:{}", self.name, self.architecture)
    }
}

impl fmt::Display for Package {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}  {}", self.id, self.installed_version)?;
        if self.held {
            write!(f, " [held]")?;
        }
        Ok(())
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Update<'a> {
    #[serde(flatten)]
    pub package: &'a Package,
    pub candidate_version: String,
    pub candidate_sources: BTreeSet<String>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Summary<'a> {
    #[serde(rename = "type")]
    kind: &'static str,
    pub checked_at: DateTime<Utc>,
    pub index_coverage: &'static str,
    pub complete: bool,
    pub unresolved_packages: Vec<&'a PackageId>,
    pub repositories: Vec<indexes::Repository>,
}

pub struct Check<'a> {
    pub updates: Vec<Update<'a>>,
    pub summary: Summary<'a>,
}

pub fn installed_packages(
    config: &Configuration,
    snapshot: Option<&Snapshot>,
) -> Result<Vec<Package>> {
    let status = Path::new(&config.status_file);
    ensure!(
        status.file_name().is_some_and(|name| name == "status"),
        "APT status path {} cannot be opened by dpkg-query, which expects a file named status",
        status.display()
    );
    fs::metadata(status)
        .with_context(|| format!("cannot stat dpkg status {}", status.display()))?;
    let admin_dir = status
        .parent()
        .and_then(Path::to_str)
        .context("cannot determine the dpkg database directory")?;
    let text = tool_text(
        "dpkg-query",
        &[
            "--admindir",
            admin_dir,
            "-W",
            "-f=${Package}\\t${Architecture}\\t${Version}\\t${db:Status-Status}\\t${db:Status-Want}\\n",
        ],
    )?;
    let mut packages = parse_inventory(&text)?;
    if let Some(snapshot) = snapshot {
        snapshot.filter(&mut packages, config);
    }
    Ok(packages)
}

fn parse_inventory(text: &str) -> Result<Vec<Package>> {
    let mut packages = Vec::new();
    for (offset, line) in text.lines().enumerate() {
        let fields: Vec<_> = line.split('\t').collect();
        let [name, architecture, version, status, want] = fields.as_slice() else {
            bail!("invalid dpkg-query record on line {}", offset + 1);
        };
        if *status == "installed" {
            ensure!(
                !name.is_empty() && !architecture.is_empty() && !version.is_empty(),
                "incomplete installed dpkg-query record on line {}",
                offset + 1
            );
            packages.push(Package {
                id: PackageId {
                    name: (*name).into(),
                    architecture: (*architecture).into(),
                },
                installed_version: (*version).into(),
                held: *want == "hold",
            });
        }
    }
    packages.sort_unstable_by(|left, right| left.id.cmp(&right.id));
    Ok(packages)
}

pub fn check<'a>(
    config: &Configuration,
    packages: &'a [Package],
    checked_at: DateTime<Utc>,
) -> Result<Check<'a>> {
    let repositories = indexes::read(checked_at)?;
    let mut updates = Vec::new();
    let mut unresolved_packages = Vec::new();

    // Bound the argument bytes without forcing small hosts to load APT repeatedly.
    let operands: Vec<_> = packages
        .iter()
        .map(|package| package.id.to_string())
        .collect();
    let mut start = 0;
    while start < operands.len() {
        let mut bytes = 0;
        let end = start
            + operands[start..]
                .iter()
                .take_while(|name| {
                    bytes += name.len() + 1 + size_of::<usize>();
                    bytes < 64 * 1024
                })
                .count();
        ensure!(end > start, "APT package argument exceeds the batch size");
        let mut args = APT_OPTIONS.to_vec();
        args.extend(["policy", "--"]);
        args.extend(operands[start..end].iter().map(String::as_str));
        let result = apt_text("apt-cache", &args)?;
        let mut policy = parse_policy(&result, &config.status_file)?;
        for package in &packages[start..end] {
            let qualified = package.id.to_string();
            let key = if policy.contains_key(qualified.as_str()) {
                qualified.as_str()
            } else if package.id.architecture == "all"
                || package.id.architecture == config.native_architecture
            {
                package.id.name.as_str()
            } else {
                qualified.as_str()
            };
            // APT can omit an operand or return an uninstalled alias. Do not
            // attach that alias's candidate to the dpkg record.
            let Some(entry) = policy
                .remove(key)
                .filter(|entry| entry.installed == Some(package.installed_version.as_str()))
            else {
                unresolved_packages.push(&package.id);
                continue;
            };
            if let Some(candidate) = entry.candidate
                && candidate != package.installed_version
                && is_newer(candidate, &package.installed_version)?
            {
                updates.push(Update {
                    package,
                    candidate_version: candidate.into(),
                    candidate_sources: entry.sources.into_iter().map(String::from).collect(),
                });
            }
        }
        start = end;
    }

    let mut files = repositories.iter().flat_map(|repo| &repo.indexes);
    let present = files.clone().any(|index| index.file.is_some());
    let missing = files.any(|index| index.file.is_none());
    let index_coverage = match (present, missing) {
        (false, _) => "none",
        (true, true) => "partial",
        (true, false) => "complete",
    };
    let complete = index_coverage == "complete"
        && unresolved_packages.is_empty()
        && !repositories.iter().any(|repo| repo.expired);
    Ok(Check {
        updates,
        summary: Summary {
            kind: "summary",
            checked_at,
            index_coverage,
            complete,
            unresolved_packages,
            repositories,
        },
    })
}

#[derive(PartialEq, Eq)]
pub struct Configuration {
    native_architecture: String,
    status_file: String,
    extended_states: Option<String>,
    lists_directory: String,
    source_list: String,
    source_parts: String,
    preferences: Option<String>,
    preference_parts: Option<String>,
}

#[derive(Eq, PartialEq, Serialize)]
struct FileStamp {
    device: u64,
    inode: u64,
    changed: (i64, i64),
}

#[derive(Eq, PartialEq)]
pub struct Snapshot {
    // Empty override directories can change the selection without adding files.
    tool_paths: BTreeMap<String, Configuration>,
    files: BTreeMap<PathBuf, Option<FileStamp>>,
    automatic: Option<BTreeSet<String>>,
}

impl Configuration {
    /// APT applies Binary::<tool> after reading global configuration. Ask
    /// apt-config to resolve those paths with the same parents and RootDir.
    pub fn live_snapshot(&self, check: bool, manual: bool) -> Result<Snapshot> {
        let mut result = self.snapshot(check, manual)?;
        if !check {
            return Ok(result);
        }
        let dump = apt_text("apt-config", &["dump"])?;
        let mut index_paths = None;
        for tool in ["apt-cache", "apt-get"] {
            let prefix = format!("binary::{tool}::");
            let mut options = Vec::new();
            for line in dump.lines() {
                let Some((key, raw)) = line.split_once(' ') else {
                    continue;
                };
                let key = key.to_ascii_lowercase();
                let Some(path) = key.strip_prefix(&prefix) else {
                    continue;
                };
                if !matches!(
                    path,
                    "dir"
                        | "dir::etc"
                        | "dir::state"
                        | "dir::state::status"
                        | "dir::state::lists"
                        | "dir::etc::sourcelist"
                        | "dir::etc::sourceparts"
                        | "dir::etc::preferences"
                        | "dir::etc::preferencesparts"
                        | "rootdir"
                ) {
                    continue;
                }
                // Intermediate nodes in the dump are empty containers.
                if raw == "\"\";" && matches!(path, "dir" | "dir::etc" | "dir::state") {
                    continue;
                }
                let output = tool_text("apt-config", &["shell", "VALUE", &key])?;
                let value = config_value(&output, "VALUE").context("invalid binary APT path")?;
                options.push(format!("{path}={value}"));
            }
            let override_config = (!options.is_empty())
                .then(|| configuration_with(&options))
                .transpose()?;
            let effective = override_config.as_ref().unwrap_or(self);
            ensure!(
                effective.status_file == self.status_file,
                "inconsistent APT package status for {tool}"
            );
            let paths = (
                effective.lists_directory.clone(),
                effective.source_list.clone(),
                effective.source_parts.clone(),
            );
            if let Some(first) = &index_paths {
                ensure!(
                    first == &paths,
                    "inconsistent APT index paths between apt-cache and apt-get"
                );
            } else {
                index_paths = Some(paths);
            }
            if let Some(config) = override_config {
                result.files.extend(config.snapshot(true, false)?.files);
                result.tool_paths.insert(tool.to_owned(), config);
            }
        }
        Ok(result)
    }

    pub fn snapshot(&self, check: bool, manual: bool) -> Result<Snapshot> {
        let status = Path::new(&self.status_file);
        let mut paths = vec![status.to_owned()];
        if let Some(directory) = status.parent() {
            // dpkg-query merges numbered journal records into status.
            snapshot_files(&mut paths, &directory.join("updates"), |path| {
                path.file_name()
                    .is_some_and(|name| name.as_bytes().iter().all(u8::is_ascii_digit))
            })?;
        }
        // APT treats a failed stat as absent. Verify access ourselves.
        let extended = manual
            .then(|| {
                self.extended_states
                    .as_deref()
                    .context("missing APT extended_states path")
            })
            .transpose()?;
        if let Some(path) = extended {
            paths.push(PathBuf::from(path));
        }
        if check {
            paths.extend([&self.lists_directory, &self.source_list].map(PathBuf::from));
            paths.extend(self.preferences.as_deref().map(PathBuf::from));
            // The lists directory and its files detect both renames and rewrites.
            snapshot_files(&mut paths, Path::new(&self.lists_directory), |path| {
                path.file_name().is_some_and(|name| name != "lock")
            })?;
            snapshot_files(&mut paths, Path::new(&self.source_parts), |path| {
                path.extension()
                    .is_some_and(|ext| ext == "list" || ext == "sources")
            })?;
            if let Some(directory) = &self.preference_parts {
                snapshot_files(&mut paths, Path::new(directory), |path| {
                    path.extension().is_none_or(|ext| ext == "pref")
                })?;
            }
            // APT uses the machine ID when applying phased updates.
            paths.push(PathBuf::from("/etc/machine-id"));
        }
        let files = paths
            .into_iter()
            .map(|path| {
                let stamp = match fs::metadata(&path) {
                    Ok(metadata) => Some(FileStamp {
                        device: metadata.dev(),
                        inode: metadata.ino(),
                        changed: (metadata.ctime(), metadata.ctime_nsec()),
                    }),
                    Err(error) if error.kind() == io::ErrorKind::NotFound => None,
                    Err(error) => {
                        return Err(error)
                            .with_context(|| format!("cannot stat {}", path.display()));
                    }
                };
                Ok((path, stamp))
            })
            .collect::<Result<_>>()?;
        let automatic = if let Some(path) = extended {
            // Keep apt-mark on the same database as dpkg-query, including
            // when Binary::apt-mark overrides the global APT configuration.
            let status = format!("Dir::State::status={}", self.status_file);
            let extended = format!("Dir::State::extended_states={path}");
            let mut args = APT_OPTIONS.to_vec();
            args.extend(["-o", &status, "-o", &extended, "showauto"]);
            Some(
                apt_text("apt-mark", &args)?
                    .lines()
                    .map(str::to_owned)
                    .collect(),
            )
        } else {
            None
        };
        Ok(Snapshot {
            files,
            automatic,
            tool_paths: BTreeMap::new(),
        })
    }
}

impl Snapshot {
    pub fn manual_only(&self) -> bool {
        self.automatic.is_some()
    }

    fn filter(&self, packages: &mut Vec<Package>, config: &Configuration) {
        let Some(names) = &self.automatic else { return };
        packages.retain(|package| {
            let id = &package.id;
            // apt-mark can omit the native or architecture-independent qualifier.
            let unqualified =
                id.architecture == config.native_architecture || id.architecture == "all";
            !(names.contains(&id.to_string()) || (unqualified && names.contains(&id.name)))
        });
    }

    pub fn fingerprint(&self, configuration: &str) -> Result<String> {
        use sha2::{Digest, Sha256};

        let files: Vec<_> = self
            .files
            .iter()
            .map(|(path, stamp)| (path.as_os_str().as_bytes(), stamp))
            .collect();
        let data = serde_json::to_vec(&(configuration, files, &self.automatic))?;
        Ok(format!("{:x}", Sha256::digest(data)))
    }
}

fn snapshot_files(
    paths: &mut Vec<PathBuf>,
    directory: &Path,
    include: impl Fn(&Path) -> bool,
) -> Result<()> {
    let entries = match fs::read_dir(directory) {
        Ok(entries) => entries,
        // APT allows omitting a snippet directory or disabling it with /dev/null.
        Err(error)
            if matches!(
                error.kind(),
                io::ErrorKind::NotFound | io::ErrorKind::NotADirectory
            ) =>
        {
            return Ok(());
        }
        Err(error) => {
            return Err(error).with_context(|| format!("cannot read {}", directory.display()));
        }
    };
    for entry in entries {
        let entry = entry?;
        let path = entry.path();
        if include(&path) {
            let kind = entry.file_type()?;
            if kind.is_file() || kind.is_symlink() {
                paths.push(path);
            }
        }
    }
    Ok(())
}

fn config_value(config: &str, name: &str) -> Option<String> {
    config
        .lines()
        .find_map(|line| {
            line.strip_prefix(name)?
                .strip_prefix("='")?
                .strip_suffix('\'')
        })
        .map(|value| value.replace("'\\''", "'"))
}

pub fn configuration() -> Result<Configuration> {
    configuration_with(&[])
}

fn configuration_with(options: &[String]) -> Result<Configuration> {
    let mut args = Vec::new();
    for option in options {
        args.extend(["-o", option.as_str()]);
    }
    args.extend([
        "shell",
        "ARCH",
        "APT::Architecture",
        "STATUS",
        "Dir::State::status/f",
        "EXTENDED",
        "Dir::State::extended_states/f",
        "LISTS",
        "Dir::State::lists/d",
        "SOURCES",
        "Dir::Etc::sourcelist/f",
        "SOURCE_PARTS",
        "Dir::Etc::sourceparts/d",
        "PREFERENCES",
        "Dir::Etc::preferences/f",
        "PREFERENCE_PARTS",
        // The /d suffix can turn an empty value into "/".
        "Dir::Etc::preferencesparts/f",
    ]);
    let config = tool_text("apt-config", &args)?;
    let value = |name: &str| config_value(&config, name);
    let required =
        |name: &str| value(name).ok_or_else(|| anyhow!("missing {name} in apt-config output"));
    Ok(Configuration {
        native_architecture: required("ARCH")?,
        status_file: required("STATUS")?,
        extended_states: value("EXTENDED").filter(|path| !path.is_empty()),
        lists_directory: required("LISTS")?,
        source_list: required("SOURCES")?,
        source_parts: required("SOURCE_PARTS")?,
        preferences: value("PREFERENCES").filter(|path| !path.is_empty()),
        preference_parts: value("PREFERENCE_PARTS").filter(|path| !path.is_empty()),
    })
}

#[derive(Debug)]
struct Policy<'a> {
    installed: Option<&'a str>,
    candidate: Option<&'a str>,
    sources: BTreeSet<&'a str>,
}

fn parse_policy<'a>(text: &'a str, status_file: &str) -> Result<BTreeMap<&'a str, Policy<'a>>> {
    let version = |line: Option<&'a str>, label: &str| {
        let value = line
            .and_then(|line| line.trim_start().strip_prefix(label))
            .map(str::trim)
            .filter(|value| !value.is_empty())
            .with_context(|| format!("missing {label} in apt-cache policy output"))?;
        Ok::<_, anyhow::Error>((value != "(none)").then_some(value))
    };

    let mut lines = text.lines().peekable();
    let mut packages = BTreeMap::new();
    while let Some(header) = lines.next() {
        let name = header
            .strip_suffix(':')
            .filter(|name| !name.is_empty() && !name.contains(char::is_whitespace))
            .context("invalid package header in apt-cache policy output")?;
        let installed = version(lines.next(), "Installed:")?;
        let candidate = version(lines.next(), "Candidate:")?;
        ensure!(
            lines.next().map(str::trim) == Some("Version table:"),
            "missing version table for {name} in apt-cache policy output"
        );

        let mut sources = BTreeSet::new();
        let mut candidate_row = false;
        while lines.peek().is_some_and(|line| line.starts_with(' ')) {
            let row = lines.next().unwrap();
            if row.starts_with("       ") {
                let (priority, source) = row
                    .trim_start()
                    .split_once(char::is_whitespace)
                    .context("invalid source row in apt-cache policy output")?;
                let source = source.trim_start();
                ensure!(
                    priority.parse::<i32>().is_ok() && !source.is_empty(),
                    "invalid source row in apt-cache policy output"
                );
                if candidate_row && source != status_file {
                    sources.insert(source);
                }
            } else {
                let row = row.trim_start();
                let row = row.strip_prefix("*** ").unwrap_or(row);
                let mut fields = row.split_whitespace();
                let current = fields.next();
                ensure!(
                    fields
                        .next()
                        .and_then(|field| field.parse::<i32>().ok())
                        .is_some(),
                    "invalid version row in apt-cache policy output"
                );
                candidate_row = current == candidate;
            }
        }

        ensure!(
            packages
                .insert(
                    name,
                    Policy {
                        installed,
                        candidate,
                        sources
                    }
                )
                .is_none(),
            "duplicate package {name} in apt-cache policy output"
        );
    }
    Ok(packages)
}

fn is_newer(candidate: &str, installed: &str) -> Result<bool> {
    let output = run_tool("dpkg", &["--compare-versions", candidate, "gt", installed])?;
    match output.status.code() {
        Some(0) => Ok(true),
        Some(1) => Ok(false),
        _ => bail!(
            "dpkg --compare-versions failed ({}): {}",
            output.status,
            String::from_utf8_lossy(&output.stderr).trim()
        ),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn inventory_uses_install_state_independently_of_hold() {
        let rows = parse_inventory(
            "shared\ti386\t1:2.1~rc1-3+deb12u1\tinstalled\thold\n\
             shared\tamd64\t1:2.1~rc1-3+deb12u1\tinstalled\tinstall\n\
             orphan\tall\t1.0\tconfig-files\tdeinstall\n",
        )
        .unwrap();
        let json = serde_json::to_value(&rows).unwrap();
        assert_eq!(
            json,
            serde_json::json!([
                {"name":"shared","architecture":"amd64","installedVersion":"1:2.1~rc1-3+deb12u1","held":false},
                {"name":"shared","architecture":"i386","installedVersion":"1:2.1~rc1-3+deb12u1","held":true}
            ])
        );
    }

    #[test]
    fn policy_keeps_every_candidate_origin_and_explicit_no_candidate() {
        let text = concat!(
            "shared:\n",
            "  Installed: 1:2.1~rc1-3\n",
            "  Candidate: 1:2.1-3\n",
            "  Version table:\n",
            "     1:2.1-3 500 (phased 80%)\n",
            "       1000 https://a.invalid stable/main amd64 Packages\n",
            "        500 https://b.invalid stable/main amd64 Packages\n",
            " *** 1:2.1~rc1-3 100\n",
            "        100 /local/dpkg/status\n",
            "shared:i386:\n",
            "  Installed: 1:2.1~rc1-3\n",
            "  Candidate: (none)\n",
            "  Version table:\n",
            " *** 1:2.1~rc1-3 -1\n",
            "        100 /local/dpkg/status\n",
        );
        let policy = parse_policy(text, "/local/dpkg/status").unwrap();
        assert_eq!(policy["shared"].candidate, Some("1:2.1-3"));
        assert_eq!(
            policy["shared"].sources,
            BTreeSet::from([
                "https://a.invalid stable/main amd64 Packages",
                "https://b.invalid stable/main amd64 Packages",
            ])
        );
        assert_eq!(policy["shared:i386"].candidate, None);
        assert!(policy["shared:i386"].sources.is_empty());
    }

    #[test]
    fn incomplete_policy_record_is_an_error() {
        assert!(parse_policy("pkg:\n  Installed: 1\n", "/var/lib/dpkg/status").is_err());
    }
}
