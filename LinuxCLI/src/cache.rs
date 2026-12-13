use crate::{Format, apt, apt_text, write_query};
use anyhow::{Result, ensure};
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use std::{
    env,
    fs::{self, DirBuilder, File, OpenOptions},
    io::{BufRead, BufReader, Read, Write},
    os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt},
    path::{Path, PathBuf},
    time::SystemTime,
};

const MAX_RESPONSE_BYTES: usize = 16 * 1024 * 1024;

#[derive(Deserialize, Serialize)]
struct Header {
    fingerprint: String,
    checked_at: DateTime<Utc>,
    expires: Option<DateTime<Utc>>,
}

/// The executable lives in its digest directory on managed SSH installs.
fn lock(command: &str) -> std::io::Result<(File, PathBuf)> {
    let executable = env::current_exe()?;
    let directory = executable.with_file_name("queries-v1");
    match DirBuilder::new().mode(0o700).create(&directory) {
        Ok(()) => {}
        Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => {}
        Err(error) => return Err(error),
    }
    let metadata = fs::symlink_metadata(&directory)?;
    // SAFETY: geteuid has no arguments and returns the process's effective UID.
    if !metadata.is_dir()
        || metadata.uid() != unsafe { libc::geteuid() }
        || metadata.mode() & 0o777 != 0o700
    {
        return Err(std::io::ErrorKind::PermissionDenied.into());
    }
    let file = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(false)
        .mode(0o600)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .open(directory.join(format!("{command}.lock")))?;
    if !file.metadata()?.is_file() {
        return Err(std::io::ErrorKind::InvalidInput.into());
    }
    file.lock()?;
    Ok((file, directory.join(format!("{command}.ndjson"))))
}

fn load(path: &Path, fingerprint: &str) -> Option<(Header, Vec<u8>)> {
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
        .open(path)
        .ok()?;
    if !file.metadata().ok()?.is_file() {
        return None;
    }
    let mut reader = BufReader::new(file.take((MAX_RESPONSE_BYTES + 1024) as u64));
    let mut header = Vec::new();
    (&mut reader)
        .take(1024)
        .read_until(b'\n', &mut header)
        .ok()?;
    let header: Header = serde_json::from_slice(&header).ok()?;
    if header.fingerprint != fingerprint {
        return None;
    }
    let mut response = Vec::new();
    reader.read_to_end(&mut response).ok()?;
    (response.len() <= MAX_RESPONSE_BYTES && response.ends_with(b"\n"))
        .then_some((header, response))
}

fn store(path: &Path, header: &Header, response: &[u8]) -> Result<()> {
    let mut temporary = tempfile::NamedTempFile::new_in(path.parent().expect("query directory"))?;
    crate::line(&mut temporary, header)?;
    temporary.write_all(response)?;
    temporary.persist(path)?;
    Ok(())
}

fn inputs(
    check: bool,
    manual: bool,
) -> Result<Option<(apt::Configuration, apt::Snapshot, String)>> {
    let configuration = apt_text("apt-config", &["dump"])?;
    // apt-config resolves the global paths. apt-get and apt-cache can override
    // them when APT merges the executable's Binary subtree into that config.
    if check
        && configuration.lines().any(|line| {
            let key = line
                .split_ascii_whitespace()
                .next()
                .unwrap_or("")
                .to_ascii_lowercase();
            key.starts_with("binary::apt-get::dir")
                || key.starts_with("binary::apt-cache::dir")
                || matches!(
                    key.as_str(),
                    "binary::apt-get::rootdir" | "binary::apt-cache::rootdir"
                )
        })
    {
        return Ok(None);
    }
    let config = apt::configuration()?;
    let snapshot = config.snapshot(check, manual)?;
    let fingerprint = snapshot.fingerprint(&configuration)?;
    Ok(Some((config, snapshot, fingerprint)))
}

fn verify_inputs(check: bool, manual: bool, fingerprint: &str, command: &str) -> Result<()> {
    ensure!(
        inputs(check, manual)?.is_some_and(|(_, _, current)| current == fingerprint),
        "APT configuration or inputs changed during the query; rerun duo {command}"
    );
    Ok(())
}

pub fn write_response(
    command: &str,
    format: Format,
    manual: bool,
    out: &mut impl Write,
) -> Result<bool> {
    let key = if manual {
        format!("{command}-manual")
    } else {
        command.to_owned()
    };
    let key = if format == Format::Source {
        format!("apt-v2-{key}")
    } else {
        key
    };
    let Ok((_lock, path)) = lock(&key) else {
        return Ok(false);
    };
    let check = command == "check";
    let Some((config, snapshot, fingerprint)) = inputs(check, manual)? else {
        return Ok(false);
    };

    if let Some((header, response)) = load(&path, &fingerprint) {
        verify_inputs(check, manual, &fingerprint, command)?;
        let now: DateTime<Utc> = SystemTime::now().into();
        if now >= header.checked_at && header.expires.is_none_or(|until| now < until) {
            out.write_all(&response)?;
            out.flush()?;
            return Ok(true);
        }
    }

    let checked_at = SystemTime::now().into();
    let mut response = Vec::new();
    let packages = apt::installed_packages(&config, Some(&snapshot))?;
    let expires = write_query(
        command,
        format,
        &config,
        &packages,
        checked_at,
        None,
        &mut response,
    )?;
    verify_inputs(check, manual, &fingerprint, command)?;
    out.write_all(&response)?;
    out.flush()?;
    if response.len() <= MAX_RESPONSE_BYTES {
        // A cache write failure must still return the live query result.
        let _ = store(
            &path,
            &Header {
                fingerprint,
                checked_at,
                expires,
            },
            &response,
        );
    }
    Ok(true)
}
