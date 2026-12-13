use crate::{APT_OPTIONS, apt_text};
use anyhow::{Context, Result, anyhow};
use chrono::{DateTime, NaiveDateTime, Utc};
use serde::Serialize;
use std::{
    collections::{BTreeMap, BTreeSet},
    fs::{self, File},
    io,
    path::{Path, PathBuf},
};

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Repository {
    pub source: String,
    release_file: Option<PathBuf>,
    pub date: Option<DateTime<Utc>>,
    pub valid_until: Option<DateTime<Utc>>,
    pub expired: bool,
    pub indexes: Vec<Index>,
}

#[derive(Serialize)]
pub struct Index {
    pub description: String,
    architecture: Option<String>,
    pub file: Option<PathBuf>,
}

#[derive(Default)]
struct Release {
    file: Option<PathBuf>,
    date: Option<DateTime<Utc>>,
    valid_until: Option<DateTime<Utc>>,
    architectures: BTreeSet<String>,
    architecture_all_disabled: bool,
    components: BTreeSet<String>,
    files: BTreeMap<String, u64>,
}

pub fn read(now: DateTime<Utc>) -> Result<Vec<Repository>> {
    // Without Release info APT includes configured targets whose files have
    // never been downloaded, using the effective Dir::State::lists path.
    let mut args = APT_OPTIONS.to_vec();
    args.extend([
        "-o",
        "APT::Get::IndexTargets::Format=",
        "indextargets",
        "--no-release-info",
        "Created-By: Packages",
    ]);
    let targets = apt_text("apt-get", &args)?;
    let mut repositories = BTreeMap::new();
    for record in targets
        .split("\n\n")
        .filter(|record| !record.trim().is_empty())
    {
        let fields: BTreeMap<_, _> = record
            .lines()
            .filter_map(|line| line.split_once(':'))
            .map(|(key, value)| (key.to_ascii_lowercase(), value.trim()))
            .collect();
        let field = |name: &str| {
            fields
                .get(&name.to_ascii_lowercase())
                .copied()
                .with_context(|| format!("missing {name} in apt-get indextargets output"))
        };
        let base = without_userinfo(field("Base-URI")?);
        let filename = field("Filename")?;
        let meta_key = field("MetaKey")?;
        let prefix = filename
            .strip_suffix(&apt_filename_part(meta_key))
            .context("cannot locate Release metadata from APT index filename")?;
        let key = (base.clone(), prefix);
        if !repositories.contains_key(&key) {
            repositories.insert(key.clone(), (read_release(prefix)?, Vec::new()));
        }
        let (release, indexes) = repositories.get_mut(&key).unwrap();
        let compression = field("CompressionTypes")?;
        let file = index_file(filename, compression)?;
        let architecture = fields.get("architecture").copied();
        // APT skips binary-all even if hashes exist when Release excludes
        // that architecture or opts out of the Packages target.
        let skips_all = architecture == Some("all")
            && !fields.contains_key("force-support-for-all")
            && (release.architecture_all_disabled
                || (!release.architectures.is_empty() && !release.architectures.contains("all")));
        // An already cached file can still feed apt-cache policy after a
        // Release opts out of acquiring it. Retain such files as evidence.
        if file.is_none()
            && (skips_all
                || !expects_file(
                    release,
                    meta_key,
                    compression,
                    architecture,
                    fields.get("component").copied(),
                    field("Optional")? == "yes",
                ))
        {
            continue;
        }
        indexes.push(Index {
            description: field("Description")?.into(),
            architecture: architecture.map(String::from),
            file,
        });
    }
    Ok(repositories
        .into_iter()
        .filter(|(_, (release, indexes))| release.file.is_some() || !indexes.is_empty())
        .map(|((source, _), (release, indexes))| Repository {
            source,
            release_file: release.file,
            date: release.date,
            valid_until: release.valid_until,
            expired: release.valid_until.is_some_and(|until| now >= until),
            indexes,
        })
        .collect())
}

// APT's URItoFileName replaces path separators and percent-quotes these
// characters. Match only the target's suffix and keep APT's supplied prefix.
fn apt_filename_part(path: &str) -> String {
    use std::fmt::Write;
    let mut filename = String::new();
    for byte in path.bytes() {
        match byte {
            b'/' => filename.push('_'),
            b'!'
            | b'@'
            | b'#'
            | b'$'
            | b'%'
            | b'^'
            | b'&'
            | b'*'
            | b'='
            | b'_'
            | b'~'
            | b'\\'
            | b'|'
            | b'{'
            | b'}'
            | b'['
            | b']'
            | b'<'
            | b'>'
            | b'"'
            | 0..=32
            | 127..=255 => {
                write!(filename, "%{byte:02x}").unwrap();
            }
            _ => filename.push(char::from(byte)),
        }
    }
    filename
}

fn without_userinfo(uri: &str) -> String {
    if let Some((scheme, rest)) = uri.split_once("://") {
        let authority_end = rest.find('/').unwrap_or(rest.len());
        if let Some((_, host)) = rest[..authority_end].rsplit_once('@') {
            return format!("{scheme}://{host}{}", &rest[authority_end..]);
        }
    }
    uri.into()
}

fn index_file(filename: &str, compression: &str) -> Result<Option<PathBuf>> {
    // Match pkgDebianIndexTargetFile::IndexFileName (uncompressed first).
    let paths = std::iter::once(filename.to_string()).chain(
        compression
            .split_whitespace()
            .filter(|kind| *kind != "uncompressed")
            .map(|kind| format!("{filename}.{kind}")),
    );
    for path in paths {
        match File::open(&path) {
            Ok(file) => {
                anyhow::ensure!(
                    file.metadata()?.is_file(),
                    "APT index is not a file: {path}"
                );
                return Ok(Some(PathBuf::from(path)));
            }
            Err(error) if error.kind() == io::ErrorKind::NotFound => {}
            Err(error) => {
                return Err(error).with_context(|| format!("cannot open APT index {path}"));
            }
        }
    }
    Ok(None)
}

fn expects_file(
    release: &Release,
    meta_key: &str,
    compression: &str,
    architecture: Option<&str>,
    component: Option<&str>,
    optional: bool,
) -> bool {
    if let Some(size) = release.files.get(meta_key) {
        // APT may skip an index whose uncompressed size is zero.
        return *size != 0;
    }
    if compression
        .split_whitespace()
        .any(|format| release.files.contains_key(&format!("{meta_key}.{format}")))
    {
        return true;
    }
    if optional
        || architecture.is_some_and(|arch| {
            !release.architectures.is_empty() && !release.architectures.contains(arch)
        })
    {
        return false;
    }
    // A Release with a supported architecture and component can omit a
    // target when there are no packages for it.
    !(architecture.is_some()
        && !release.architectures.is_empty()
        && !release.files.is_empty()
        && component.is_none_or(|component| {
            release.components.is_empty() || release.components.contains(component)
        }))
}

fn read_release(prefix: &str) -> Result<Release> {
    for suffix in ["InRelease", "Release"] {
        let path = PathBuf::from(format!("{prefix}{suffix}"));
        match fs::read_to_string(&path) {
            Ok(text) => return parse_release(&path, &text),
            Err(error) if error.kind() == io::ErrorKind::NotFound => {}
            Err(error) => {
                return Err(error).with_context(|| format!("cannot read {}", path.display()));
            }
        }
    }
    Ok(Release::default())
}

fn parse_release(path: &Path, text: &str) -> Result<Release> {
    let mut lines = text.lines().peekable();
    if lines.peek() == Some(&"-----BEGIN PGP SIGNED MESSAGE-----") {
        for line in lines.by_ref() {
            if line.is_empty() {
                break;
            }
        }
    }
    let mut release = Release {
        file: Some(path.into()),
        ..Release::default()
    };
    let mut hashes = false;
    for line in lines {
        if line.starts_with("-----BEGIN PGP SIGNATURE-----") {
            break;
        }
        let continuation = line.starts_with([' ', '\t']);
        let (key, value) = if continuation {
            ("", line)
        } else {
            let Some(pair) = line.split_once(':') else {
                continue;
            };
            pair
        };
        let field = key.to_ascii_lowercase();
        if !continuation {
            hashes = matches!(field.as_str(), "md5sum" | "sha1" | "sha256" | "sha512");
        }
        let value = value.trim();
        if hashes && !value.is_empty() {
            let parts: Vec<_> = value.split_whitespace().collect();
            let [_, size, file] = parts.as_slice() else {
                return Err(anyhow!("invalid checksum entry in {}", path.display()));
            };
            release.files.insert(
                (*file).into(),
                size.parse()
                    .with_context(|| format!("invalid index size in {}", path.display()))?,
            );
        }
        match field.as_str() {
            "date" => release.date = Some(release_date(key, value, path)?),
            "valid-until" => release.valid_until = Some(release_date(key, value, path)?),
            "architectures" => {
                release.architectures = value.split_whitespace().map(String::from).collect()
            }
            "no-support-for-architecture-all" => {
                release.architecture_all_disabled =
                    value.split_whitespace().any(|target| target == "Packages");
            }
            "components" => {
                for component in value.split_whitespace() {
                    release.components.insert(component.into());
                    if let Some((_, alias)) = component.rsplit_once('/') {
                        release.components.insert(alias.into());
                    }
                }
            }
            _ => {}
        }
    }
    Ok(release)
}

fn release_date(key: &str, value: &str, path: &Path) -> Result<DateTime<Utc>> {
    parse_apt_date(value).with_context(|| format!("invalid {key} in {}: {value}", path.display()))
}

fn parse_apt_date(value: &str) -> Option<DateTime<Utc>> {
    // The APT Release parser accepts UTC RFC 1123, asctime and RFC 850 dates.
    let parts: Vec<_> = value.split_whitespace().collect();
    let utc = |zone: &str| matches!(zone, "GMT" | "UTC" | "Z") || zone.parse::<i32>() == Ok(0);
    let (day, month, year, time) = match parts.as_slice() {
        [weekday, day, month, year, time, zone] if weekday.ends_with(',') && utc(zone) => {
            (*day, *month, year.parse::<i32>().ok()?, *time)
        }
        [weekday, month, day, time, year] if !weekday.ends_with(',') => {
            (*day, *month, year.parse::<i32>().ok()?, *time)
        }
        [weekday, date, time, zone] if weekday.ends_with(',') && utc(zone) => {
            let (day, rest) = date.split_once('-')?;
            let (month, year) = rest.split_once('-')?;
            (
                day,
                month,
                1900 + i32::from(year.parse::<u16>().ok()?),
                *time,
            )
        }
        _ => return None,
    };
    NaiveDateTime::parse_from_str(
        &format!("{day} {month} {year:04} {time}"),
        "%e %b %Y %H:%M:%S",
    )
    .ok()
    .map(|date| date.and_utc())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn signed_release_keeps_published_time_and_expiry_separate() {
        let release = parse_release(
            Path::new("InRelease"),
            concat!(
                "-----BEGIN PGP SIGNED MESSAGE-----\n",
                "Hash: SHA256\n\n",
                "Suite: noble-updates\n",
                "Date: Fri, 30 Oct 2026  6:54:39 UTC\n",
                "Valid-Until: Fri, 06 Nov 2026 06:54:39 GMT\n",
                "SHA256:\n",
                "  deadbeef 125 main/binary-amd64/Packages.xz\n",
                "-----BEGIN PGP SIGNATURE-----\n",
            ),
        )
        .unwrap();
        assert_eq!(
            release.date.unwrap().to_rfc3339(),
            "2026-10-30T06:54:39+00:00"
        );
        assert_eq!(
            release.valid_until.unwrap().to_rfc3339(),
            "2026-11-06T06:54:39+00:00"
        );
        assert_eq!(release.files["main/binary-amd64/Packages.xz"], 125);
    }
}
