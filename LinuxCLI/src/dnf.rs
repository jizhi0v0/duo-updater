use crate::{line, source_header};
use anyhow::{Context, Result, ensure};
use chrono::{DateTime, Utc};
use serde::Serialize;
use std::{
    collections::{BTreeMap, BTreeSet},
    io::Write,
    process::Command,
    time::SystemTime,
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
}

impl Query {
    fn new() -> Result<Self> {
        Ok(Self {
            scratch: tempfile::tempdir()?,
        })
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
            .arg(format!("--setopt=cachedir={dir}"))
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
        parse(&self.run(&["repoquery", scope, "--queryformat", FORMAT])?)
    }

    fn candidates(&self) -> Result<BTreeMap<Package, String>> {
        let repos: Vec<serde_json::Value> =
            serde_json::from_str(&self.run(&["repo", "list", "--enabled", "--json"])?)?;
        ensure!(!repos.is_empty(), "no enabled DNF5 repositories");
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
        pair(latest, upgrades)
    }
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

fn pair(
    latest: BTreeSet<Package>,
    upgrades: BTreeSet<Package>,
) -> Result<BTreeMap<Package, String>> {
    let installed: BTreeMap<_, _> = latest.iter().map(|p| ((&p.name, &p.arch), p)).collect();
    ensure!(installed.len() == latest.len(), "ambiguous installed RPM");
    let mut result = BTreeMap::new();
    for update in upgrades {
        let current = installed
            .get(&(&update.name, &update.arch))
            .context("unmatched DNF5 upgrade")?;
        ensure!(
            result.insert((*current).clone(), update.evr).is_none(),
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
    let query = Query::new()?;
    let packages = query.installed(manual)?;
    let check = command == "check";
    let checked_at: DateTime<Utc> = SystemTime::now().into();
    let candidates = if check {
        let results = query.candidates()?;
        ensure!(
            query.installed(manual)? == packages,
            "installed RPMs changed during check"
        );
        results
    } else {
        BTreeMap::new()
    };
    write_response(command, packages, candidates, checked_at, &mut out)
}

fn write_response(
    command: &str,
    packages: BTreeSet<Package>,
    mut candidates: BTreeMap<Package, String>,
    checked_at: DateTime<Utc>,
    mut out: impl Write,
) -> Result<()> {
    let check = command == "check";
    let rows: Vec<_> = packages
        .into_iter()
        .filter_map(|pkg| {
            let candidate_version = candidates.remove(&pkg);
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
        line(
            &mut out,
            &serde_json::json!({"type":"summary", "checkedAt":checked_at, "complete":true}),
        )?;
    }
    out.flush()?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shared_fedora_response() {
        let packages = parse("vim-minimal|x86_64|2:9.2.1202-1.fc43\n").unwrap();
        let updates = parse("vim-minimal|x86_64|2:9.2.1302-3.fc43\n").unwrap();
        let candidates = pair(packages.clone(), updates).unwrap();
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
    fn inventory_and_candidates_preserve_rpm_identity() {
        let all = parse("kernel|x86_64|1-1\nkernel|x86_64|2-1\nkernel|i686|2-1\n").unwrap();
        assert_eq!(all.len(), 3);
        let latest = parse("kernel|x86_64|2-1\nkernel|i686|2-1\n").unwrap();
        let upgrades = parse("kernel|x86_64|1:1-3\n").unwrap();
        let pairs = pair(latest, upgrades).unwrap();
        assert_eq!(pairs.len(), 1);
        let (pkg, evr) = pairs.first_key_value().unwrap();
        assert_eq!((&*pkg.arch, &*pkg.evr, &**evr), ("x86_64", "2-1", "1:1-3"));
        assert!(parse("kernel|x86_64|2-").is_err());
    }
}
