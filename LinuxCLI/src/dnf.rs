use crate::{line, source_header};
use anyhow::{Context, Result, ensure};
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{
    collections::{BTreeMap, BTreeSet},
    io::Write,
    os::unix::fs::PermissionsExt,
    process::Command,
    time::SystemTime,
};
use std::{
    fs,
    path::{Path, PathBuf},
};

const FORMAT: &str = r"%{name}|%{arch}|%{evr}\n";

pub fn available() -> bool {
    // Fedora's dnf and yum are aliases. Only register the versioned executable.
    Query::new()
        .and_then(|query| query.run(&["--version"]))
        .is_ok_and(|version| version.starts_with("dnf5 version 5."))
}

struct Query {
    scratch: tempfile::TempDir,
    release: String,
}

impl Query {
    fn new() -> Result<Self> {
        // DNF even opens the host rpmdb to determine releasever for --version.
        // Supply Fedora's release explicitly before running any DNF command.
        let os = fs::read_to_string("/etc/os-release")?;
        let field = |key: &str| {
            os.lines()
                .find_map(|line| line.strip_prefix(key))
                .map(|s| s.trim_matches('"'))
        };
        ensure!(field("ID=") == Some("fedora"), "expected Fedora");
        let release = field("VERSION_ID=").context("missing Fedora version")?;
        ensure!(!release.is_empty(), "empty Fedora version");
        Ok(Self {
            scratch: tempfile::Builder::new()
                .permissions(fs::Permissions::from_mode(0o700))
                .tempdir()?,
            release: release.into(),
        })
    }

    fn resolve_release(&mut self) -> Result<()> {
        // Bootstrap configuration without asking libdnf to open the live RPM DB.
        let config = self.run(&["--dump-main-config"])?;
        let dirs = config
            .lines()
            .find_map(|line| line.strip_prefix("varsdir = "))
            .context("missing DNF varsdir")?;
        for dir in dirs.split(',').map(str::trim).filter(|s| !s.is_empty()) {
            // --use-host-config resolves relative variable directories from /,
            // independent of the SSH login directory and the private installroot.
            let path = Path::new("/").join(dir).join("releasever");
            if path.try_exists()? {
                self.release = fs::read_to_string(path)?
                    .lines()
                    .next()
                    .unwrap_or_default()
                    .to_owned();
            }
        }
        if let Ok(value) = std::env::var("DNF_VAR_releasever") {
            self.release = value;
        }
        ensure!(!self.release.is_empty(), "empty Fedora version");
        Ok(())
    }

    fn run(&self, args: &[&str]) -> Result<String> {
        // Even cache-only queries can copy system metadata and build per-user
        // indexes. Give libdnf a private cache and log directory for this read.
        let dir = self
            .scratch
            .path()
            .to_str()
            .context("invalid temporary directory")?;
        let output = Command::new("dnf5")
            .env("LC_ALL", "C")
            .args([
                "--quiet",
                "--cacheonly",
                "--no-plugins",
                "--setopt=*.skip_if_unavailable=False",
                "--setopt=build_cache=False",
            ])
            .arg("--use-host-config")
            .arg(format!("--releasever={}", self.release))
            .arg(format!("--installroot={dir}"))
            .args(
                (args != ["--dump-main-config"]).then(|| format!("--setopt=cachedir={dir}/cache")),
            )
            .arg(format!("--setopt=logdir={dir}"))
            .args(args)
            .output()
            .context("could not run dnf5")?;
        ensure!(
            output.status.success() && output.stderr.is_empty(),
            "DNF5 offline query failed: {}",
            String::from_utf8_lossy(&output.stderr).trim()
        );
        Ok(String::from_utf8(output.stdout)?)
    }

    fn installed(&self, manual: bool) -> Result<BTreeSet<Package>> {
        let scope = if manual {
            "--userinstalled"
        } else {
            "--installed"
        };
        parse(&self.run(&[
            "--setopt=disable_excludes=*",
            "repoquery",
            scope,
            "--queryformat",
            FORMAT,
        ])?)
    }

    // Use the account's repository metadata first, then the system copy for
    // repositories absent from the user cache. Leave generated solv files behind.
    fn stage_metadata(&self, config: &str, enabled: &BTreeSet<String>) -> Result<BTreeSet<String>> {
        let mut expired = BTreeSet::new();
        for key in ["cachedir = ", "system_cachedir = "] {
            let configured = config
                .lines()
                .find_map(|line| line.strip_prefix(key))
                .context("missing DNF cache path")?;
            let live =
                Path::new("/").join(Path::new(configured).strip_prefix(self.scratch.path())?);
            if !live.try_exists()? {
                continue;
            }
            for entry in fs::read_dir(live)? {
                let entry = entry?;
                let Ok(name) = entry.file_name().into_string() else {
                    continue;
                };
                if !enabled.contains(&name) {
                    continue;
                }
                let from = entry.path().join("repodata");
                let to = self
                    .scratch
                    .path()
                    .join("cache")
                    .join(&name)
                    .join("repodata");
                if !entry.file_type()?.is_dir()
                    || to.exists()
                    || !from.join("repomd.xml").try_exists()?
                {
                    continue;
                }
                // A partial account cache must not shadow usable system metadata.
                let index = fs::read_to_string(from.join("repomd.xml"))?;
                if !has_primary(&index, &from) {
                    continue;
                }
                if entry.path().join("attrs/expired").try_exists()? {
                    expired.insert(name);
                }
                fs::create_dir_all(&to)?;
                for file in fs::read_dir(from)? {
                    let file = file?;
                    if !file.file_type()?.is_file() {
                        continue;
                    }
                    let target = to.join(file.file_name());
                    let mut input = fs::File::open(file.path())?;
                    let mut output = fs::File::create(target)?;
                    std::io::copy(&mut input, &mut output)?;
                    output.set_modified(input.metadata()?.modified()?)?;
                }
            }
        }
        Ok(expired)
    }

    fn configuration(&self, check: bool) -> Result<(String, String)> {
        let main = self.run(&["--dump-main-config"])?;
        ensure!(
            main.lines()
                .any(|line| line == "system_state_dir = /usr/lib/sysimage/libdnf5")
                && crate::tool_text("rpm", &["--eval", "%{_dbpath}"])?.trim()
                    == "/usr/lib/sysimage/rpm",
            "unsupported DNF or RPM state path"
        );
        let repos = if check {
            self.run(&["--dump-repo-config=*"])?
        } else {
            String::new()
        };
        Ok((main, repos))
    }

    fn candidates(
        &self,
        scope: &BTreeSet<Package>,
        (config, repo_config): &(String, String),
    ) -> Result<Candidates> {
        let check_age = !config
            .lines()
            .any(|line| line == "check_config_file_age = 0");
        let enabled = enabled_caches(repo_config)?;
        let expired = self.stage_metadata(config, &enabled)?;
        let repos: Vec<Repository> =
            serde_json::from_str(&self.run(&["repo", "info", "--enabled", "--json"])?)?;
        ensure!(
            !repos.is_empty()
                && repos
                    .iter()
                    .map(Repository::cache_key)
                    .collect::<BTreeSet<_>>()
                    == enabled,
            "inconsistent DNF5 repositories"
        );
        let upgrades = parse(&self.run(&[
            "repoquery",
            "--upgrades",
            "--latest-limit=1",
            "--queryformat",
            FORMAT,
        ])?)?;
        // Let libdnf order EVRs, including epochs, releases and install-only
        // packages. An upgrade belongs to the newest installed instance only.
        let latest = parse(&self.run(&[
            "repoquery",
            "--installed",
            "--latest-limit=1",
            "--queryformat",
            FORMAT,
        ])?)?;
        let mut result = pair(latest, upgrades, scope)?;
        let now: DateTime<Utc> = SystemTime::now().into();
        for repo in repos {
            if expired.contains(&repo.cache_key()) || !repo.fresh(now.timestamp(), check_age) {
                result.issues.stale_repositories.insert(repo.id);
            }
        }
        Ok(result)
    }
}

fn has_primary(index: &str, repodata: &Path) -> bool {
    let Ok(doc) = roxmltree::Document::parse(index) else {
        return false;
    };
    doc.root_element()
        .children()
        .filter(|node| {
            node.has_tag_name("data")
                && matches!(node.attribute("type"), Some("primary" | "primary_zck"))
        })
        .flat_map(|node| node.children())
        .any(|node| {
            if !node.has_tag_name("location") {
                return false;
            }
            let Some(name) = node
                .attribute("href")
                .and_then(|href| href.strip_prefix("repodata/"))
            else {
                return false;
            };
            !name.contains('/')
                && repodata
                    .join(name)
                    .symlink_metadata()
                    .is_ok_and(|meta| meta.is_file())
        })
}

#[derive(Clone, Debug, Eq, PartialEq, Ord, PartialOrd)]
struct Package {
    name: String,
    arch: String,
    evr: String,
}

fn parse(text: &str) -> Result<BTreeSet<Package>> {
    ensure!(
        text.is_empty() || text.ends_with('\n'),
        "incomplete DNF5 response"
    );
    text.lines()
        .map(|line| {
            let parts: Vec<_> = line.split('|').collect();
            ensure!(
                parts.len() == 3
                    && parts
                        .iter()
                        .all(|part| !part.is_empty() && !part.contains(char::is_whitespace)),
                "invalid DNF5 package"
            );
            Ok(Package {
                name: parts[0].into(),
                arch: parts[1].into(),
                evr: parts[2].into(),
            })
        })
        .collect()
}

#[derive(Deserialize)]
struct Repository {
    id: String,
    timestamp: i64,
    metadata_expire: i64,
    repo_file_path: String,
    metalink: String,
    mirrorlist: String,
    base_url: Vec<String>,
}

// repo info requires metadata. Use the resolved configuration to select the
// cache directories first, then cross-check their identities against repo info.
fn enabled_caches(config: &str) -> Result<BTreeSet<String>> {
    let mut keys = BTreeSet::new();
    for block in config.split("======== \"").skip(1) {
        let (id, options) = block
            .split_once("\" repository configuration: ========")
            .context("invalid DNF5 repository configuration")?;
        let value = |key: &str| {
            options
                .lines()
                .find_map(|line| line.strip_prefix(key))
                .unwrap_or("")
        };
        if value("enabled = ") != "1" {
            continue;
        }
        let base = value("baseurl = ").split(", ").next().unwrap_or_default();
        keys.insert(cache_key(
            id,
            value("metalink = "),
            value("mirrorlist = "),
            base,
        ));
    }
    ensure!(!keys.is_empty(), "no enabled DNF5 repositories");
    Ok(keys)
}

fn cache_key(id: &str, metalink: &str, mirrorlist: &str, base: &str) -> String {
    let origin = [metalink, mirrorlist, base]
        .into_iter()
        .find(|value| !value.is_empty())
        .unwrap_or(id);
    let digest = format!("{:x}", Sha256::digest(origin.as_bytes()));
    format!("{id}-{}", &digest[..16])
}

impl Repository {
    // Match libdnf5 ConfigRepo::get_unique_id, including the resolved URL.
    fn cache_key(&self) -> String {
        cache_key(
            &self.id,
            &self.metalink,
            &self.mirrorlist,
            self.base_url.first().map_or("", String::as_str),
        )
    }

    fn fresh(&self, now: i64, check_config_age: bool) -> bool {
        if self.timestamp <= 0 || self.timestamp > now {
            return false;
        }
        if self.metadata_expire == -1 {
            return true;
        }
        if check_config_age && !self.repo_file_path.is_empty() {
            use std::os::unix::fs::MetadataExt;
            let Ok(meta) = fs::metadata(&self.repo_file_path) else {
                return false;
            };
            if meta.mtime() > self.timestamp {
                return false;
            }
        }
        now - self.timestamp < self.metadata_expire
    }
}

#[derive(Default)]
struct Candidates {
    versions: BTreeMap<Package, String>,
    issues: Issues,
}

#[derive(Default, Serialize)]
#[serde(rename_all = "camelCase")]
struct Issues {
    stale_repositories: BTreeSet<String>,
    unmatched_packages: BTreeSet<String>,
}

impl Issues {
    fn is_empty(&self) -> bool {
        self.stale_repositories.is_empty() && self.unmatched_packages.is_empty()
    }
}

// SQLite may write its shared memory and WAL files even for a read. Work
// against a private installroot, and reject changes while copying or querying.
fn state_files() -> Result<BTreeMap<PathBuf, SystemTime>> {
    let mut files = BTreeMap::new();
    for dir in ["usr/lib/sysimage/rpm", "usr/lib/sysimage/libdnf5"] {
        for file in fs::read_dir(Path::new("/").join(dir))? {
            let file = file?;
            let path = Path::new(dir).join(file.file_name());
            let name = file.file_name();
            if name == "rpmdb.sqlite"
                || name == "rpmdb.sqlite-wal"
                || path.extension().is_some_and(|ext| ext == "toml")
            {
                ensure!(file.file_type()?.is_file(), "invalid RPM input");
                files.insert(path, file.metadata()?.modified()?);
            }
        }
    }
    ensure!(
        files.contains_key(Path::new("usr/lib/sysimage/rpm/rpmdb.sqlite")),
        "missing RPM database"
    );
    Ok(files)
}

fn pair(
    latest: BTreeSet<Package>,
    upgrades: BTreeSet<Package>,
    scope: &BTreeSet<Package>,
) -> Result<Candidates> {
    let installed: BTreeMap<_, _> = latest.iter().map(|p| ((&p.name, &p.arch), p)).collect();
    ensure!(installed.len() == latest.len(), "ambiguous installed RPM");
    let mut result = Candidates::default();
    for update in upgrades {
        let Some(current) = installed.get(&(&update.name, &update.arch)) else {
            // A noarch to native transition may offer multiple architectures.
            if scope.iter().any(|pkg| pkg.name == update.name) {
                result.issues.unmatched_packages.insert(update.name);
            }
            continue;
        };
        ensure!(
            result
                .versions
                .insert((*current).clone(), update.evr)
                .is_none(),
            "ambiguous DNF5 upgrade"
        );
    }
    Ok(result)
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Row {
    #[serde(rename = "entryID")]
    entry_id: String,
    name: String,
    architecture: String,
    installed_version: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    candidate_version: Option<String>,
}

pub fn run(command: &str, manual: bool, mut out: impl Write) -> Result<()> {
    let mut query = Query::new()?;
    query.resolve_release()?;
    let check = command == "check";
    let config = query.configuration(check)?;
    let inputs = state_files()?;
    for path in inputs.keys() {
        let to = query.scratch.path().join(path);
        fs::create_dir_all(to.parent().unwrap())?;
        fs::copy(Path::new("/").join(path), to)?;
    }
    let packages = query.installed(manual)?;
    let checked_at: DateTime<Utc> = SystemTime::now().into();
    let candidates = if command == "check" {
        query.candidates(&packages, &config)?
    } else {
        Candidates::default()
    };
    ensure!(
        inputs == state_files()?,
        "installed RPMs changed during query"
    );
    ensure!(
        config == query.configuration(check)?,
        "DNF configuration changed during query"
    );
    write_response(command, packages, candidates, checked_at, &mut out)
}

fn write_response(
    command: &str,
    packages: BTreeSet<Package>,
    mut candidates: Candidates,
    checked_at: DateTime<Utc>,
    mut out: impl Write,
) -> Result<()> {
    let check = command == "check";
    let rows: Vec<_> = packages
        .into_iter()
        .filter_map(|pkg| {
            let candidate_version = candidates.versions.remove(&pkg);
            if check && candidate_version.is_none() {
                return None;
            }
            Some(Row {
                entry_id: format!("{}|{}|{}", pkg.name, pkg.arch, pkg.evr),
                name: pkg.name,
                architecture: pkg.arch,
                installed_version: pkg.evr,
                candidate_version,
            })
        })
        .collect();
    source_header(&mut out, "dnf5", command, rows.len())?;
    for row in rows {
        line(&mut out, &row)?;
    }
    if check {
        let complete = candidates.issues.is_empty();
        let mut summary =
            serde_json::json!({"type":"summary", "checkedAt":checked_at, "complete":complete});
        if !complete {
            summary["dnf5"] = serde_json::to_value(candidates.issues)?;
        }
        line(&mut out, &summary)?;
    }
    out.flush()?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_enabled_cache_identities_are_staged() {
        let config = r#"======== "updates" repository configuration: ========
enabled = 1
baseurl = https://first.example, https://second.example
======== "disabled" repository configuration: ========
enabled = 0
metalink = https://disabled.example
"#;
        assert_eq!(
            enabled_caches(config).unwrap(),
            BTreeSet::from([cache_key("updates", "", "", "https://first.example")])
        );
        assert!(enabled_caches(&config.replace("enabled = 1", "enabled = 0")).is_err());
    }

    #[test]
    fn primary_requires_the_referenced_file() {
        let dir = tempfile::tempdir().unwrap();
        let xml = r#"<repomd><data type="primary"><location href="repodata/abc-primary.xml.gz"/></data>
                       <data type="primary_zck"><location href="repodata/xyz-primary.xml.zck"/></data></repomd>"#;
        fs::write(dir.path().join("primary.xml.gz"), b"stale").unwrap();
        assert!(!has_primary(xml, dir.path()));
        fs::write(dir.path().join("xyz-primary.xml.zck"), b"current").unwrap();
        assert!(has_primary(xml, dir.path()));
    }

    #[test]
    fn repository_expiration() {
        let mut repo = Repository {
            id: "updates".into(),
            timestamp: 100,
            metadata_expire: 60,
            repo_file_path: String::new(),
            metalink: String::new(),
            mirrorlist: String::new(),
            base_url: vec![],
        };
        assert!(repo.fresh(159, true));
        assert!(!repo.fresh(160, true));
        assert!(!repo.fresh(99, true));
        let newer_config = tempfile::NamedTempFile::new().unwrap();
        repo.repo_file_path = newer_config.path().display().to_string();
        assert!(!repo.fresh(159, true));
        assert!(repo.fresh(159, false));
        repo.metadata_expire = -1;
        assert!(repo.fresh(999, true));
    }

    #[test]
    fn shared_fedora_response() {
        let packages = parse("vim-minimal|x86_64|2:9.2.1202-1.fc43\n").unwrap();
        let updates = parse("vim-minimal|x86_64|2:9.2.1302-3.fc43\n").unwrap();
        let candidates = pair(packages.clone(), updates, &packages).unwrap();
        let mut data = Vec::new();
        write_response(
            "check",
            packages,
            candidates,
            "2026-12-13T11:52:26Z".parse().unwrap(),
            &mut data,
        )
        .unwrap();
        assert_eq!(data, include_bytes!("../tests/fixtures/v2/dnf5.ndjson"));
    }

    #[test]
    fn incomplete_check_keeps_repository_and_architecture_evidence() {
        let packages = parse("tool|noarch|1-1\n").unwrap();
        let upgrades = parse("tool|x86_64|2-1\n").unwrap();
        let mut candidates = pair(packages.clone(), upgrades, &packages).unwrap();
        candidates
            .issues
            .stale_repositories
            .insert("droplet-agent".into());
        let mut data = Vec::new();
        write_response(
            "check",
            packages,
            candidates,
            "2026-12-13T11:52:26Z".parse().unwrap(),
            &mut data,
        )
        .unwrap();
        assert_eq!(
            data,
            include_bytes!("../tests/fixtures/v2/dnf5-incomplete.ndjson")
        );
    }

    #[test]
    fn inventory_and_candidates_preserve_rpm_identity() {
        let all = parse("kernel|x86_64|1-1\nkernel|x86_64|2-1\nkernel|i686|2-1\n").unwrap();
        assert_eq!(all.len(), 3);
        let latest = parse("kernel|x86_64|2-1\nkernel|i686|2-1\n").unwrap();
        let upgrades = parse("kernel|x86_64|1:1-3\nother|i686|1-1\n").unwrap();
        assert!(
            pair(latest.clone(), upgrades.clone(), &all)
                .unwrap()
                .issues
                .is_empty()
        );
        let scope = parse("kernel|x86_64|2-1\nother|noarch|1-0\n").unwrap();
        let pairs = pair(latest, upgrades, &scope).unwrap();
        assert_eq!(
            pairs.issues.unmatched_packages,
            BTreeSet::from(["other".into()])
        );
        assert_eq!(pairs.versions.len(), 1);
        let (pkg, evr) = pairs.versions.first_key_value().unwrap();
        assert_eq!((&*pkg.arch, &*pkg.evr, &**evr), ("x86_64", "2-1", "1:1-3"));
        assert!(parse("kernel|x86_64|2-").is_err());
    }
}
