mod apt;
mod cache;
mod dnf;
#[cfg(all(
    target_os = "linux",
    any(target_arch = "x86_64", target_arch = "aarch64")
))]
mod fingerprints;
mod indexes;

use anyhow::{Context, Result};
use chrono::{DateTime, Utc};
use serde::Serialize;
use std::{
    io::{self, Write},
    process::{Command, ExitCode, Output},
    time::SystemTime,
};

#[derive(Clone, Copy, PartialEq)]
enum Format {
    Text,
    Legacy,
    Source,
}

const SCHEMA_VERSION: u8 = 1;
const CLI_BUILD: &str = match option_env!("DUO_LINUX_BUILD") {
    Some(build) => build,
    None => "development",
};
const CLI_CHANNEL: &str = match option_env!("DUO_LINUX_CHANNEL") {
    Some(channel) => channel,
    None => "development",
};

const USAGE: &str = "Usage: duo <list|check> [--json [--schema 1]] [--manual-only]\n       duo <list|check> --source <apt|dnf5> --json --schema 2 [--manual-only]\n       duo capabilities --json\n\n  list   List installed packages (default: APT).\n  check  Show newer candidates from local repository metadata.\n\n  --manual-only  Query only manually installed packages.\n  --json  Write newline-delimited JSON.";

fn fingerprint_index_stdin() -> bool {
    cfg!(all(
        target_os = "linux",
        any(target_arch = "x86_64", target_arch = "aarch64")
    )) && matches!(CLI_CHANNEL, "development" | "ci")
}

fn main() -> ExitCode {
    let args: Vec<_> = std::env::args_os().skip(1).collect();
    let args: Vec<_> = args.iter().map(|arg| arg.to_str().unwrap_or("")).collect();
    if args == ["capabilities", "--json"] {
        let mut sources = Vec::new();
        if apt::configuration().is_ok() && tool_text("dpkg-query", &["--version"]).is_ok() {
            let mut operations = serde_json::json!({"list": [2]});
            if tool_text("apt-cache", &["--version"]).is_ok()
                && tool_text("apt-get", &["--version"]).is_ok()
            {
                operations["check"] = serde_json::json!([2]);
            }
            sources.push(serde_json::json!({"id":"apt","group":"APT","operations":operations}));
        }
        let apt = !sources.is_empty();
        if dnf::available() {
            sources.push(serde_json::json!({"id":"dnf5","group":"DNF","operations":{"list":[2],"check":[2]}}));
        }
        let backend = if apt {
            "apt"
        } else if sources.is_empty() {
            "none"
        } else {
            "dnf5"
        };
        if fingerprint_index_stdin() {
            sources.push(
                serde_json::json!({"id":"fingerprints","group":"CLI","operations":{"list":[3]}}),
            );
        }
        let legacy = if apt {
            serde_json::json!({"list":[SCHEMA_VERSION],"check":[SCHEMA_VERSION]})
        } else {
            serde_json::json!({})
        };
        let mut capabilities = serde_json::json!({
            "handshakeVersion": 1,
            "platform": "linux",
            "directory": {"version":1,"sources":sources},
            "backend": backend,
            "version": env!("CARGO_PKG_VERSION"),
            "build": CLI_BUILD,
            "channel": CLI_CHANNEL,
            "queryCache": apt,
            "manualOnly": true,
            "operations": legacy
        });
        if fingerprint_index_stdin() {
            capabilities["fingerprintIndexStdin"] = true.into();
            // Older clients require the fingerprint directory to contain exactly list:[3].
            capabilities["fingerprintObservations"] = serde_json::json!([4]);
            capabilities["fingerprintBindings"] = serde_json::json!([1]);
        }
        return report(line(&mut io::stdout().lock(), &capabilities));
    }

    #[cfg(all(
        target_os = "linux",
        any(target_arch = "x86_64", target_arch = "aarch64")
    ))]
    if fingerprint_index_stdin()
        && let [
            "list",
            "--source",
            "fingerprints",
            "--json",
            "--schema",
            schema @ ("3" | "4"),
            "--index-stdin",
            slot @ ("current" | "previous"),
            digest,
        ] = args.as_slice()
    {
        if *schema == "4" && *slot == "current" {
            return report(fingerprints::observations::from_stream(
                io::stdin().lock(),
                io::stdout().lock(),
                digest,
            ));
        }
        if *schema != "3" {
            return ExitCode::from(2);
        }
        return report(fingerprints::from_stream(
            io::stdin().lock(),
            io::stdout().lock(),
            slot,
            digest,
        ));
    }

    let manual = args.ends_with(&["--manual-only"]);
    let args = if manual {
        &args[..args.len() - 1]
    } else {
        &args[..]
    };
    let (command, format, cache) = match args {
        ["--version"] => {
            println!("duo {}", env!("CARGO_PKG_VERSION"));
            return ExitCode::SUCCESS;
        }
        ["help" | "-h" | "--help"] | ["list" | "check", "-h" | "--help"] => {
            println!("{USAGE}");
            return ExitCode::SUCCESS;
        }
        [command @ ("list" | "check")] => (*command, Format::Text, false),
        [command @ ("list" | "check"), "--json"] => (*command, Format::Legacy, false),
        [command @ ("list" | "check"), "--json", "--schema", version]
            if version.parse::<u8>() == Ok(SCHEMA_VERSION) =>
        {
            (*command, Format::Legacy, false)
        }
        [
            command @ ("list" | "check"),
            "--json",
            "--schema",
            version,
            "--cache",
        ] if version.parse::<u8>() == Ok(SCHEMA_VERSION) => (*command, Format::Legacy, true),
        [
            command @ ("list" | "check"),
            "--source",
            source @ ("apt" | "dnf5"),
            "--json",
            "--schema",
            "2",
            rest @ ..,
        ] if rest.is_empty() || rest == ["--cache"] => {
            if *source == "dnf5" {
                return report(dnf::run(command, manual, io::stdout().lock()));
            }
            (*command, Format::Source, !rest.is_empty())
        }
        _ => {
            eprintln!("{USAGE}");
            return ExitCode::from(2);
        }
    };

    report(run(command, format, cache, manual, io::stdout().lock()))
}

fn report(result: Result<()>) -> ExitCode {
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("duo: {error:#}");
            ExitCode::FAILURE
        }
    }
}

fn run(
    command: &str,
    format: Format,
    cache: bool,
    manual: bool,
    mut out: impl Write,
) -> Result<()> {
    if cache && cache::write_response(command, format, manual, &mut out)? {
        return Ok(());
    }
    let config = apt::configuration()?;
    let now = SystemTime::now().into();
    let before = (command == "check" || manual)
        .then(|| config.live_snapshot(command == "check", manual))
        .transpose()?;
    let packages = apt::installed_packages(&config, before.as_ref())?;
    write_query(
        command,
        format,
        &config,
        &packages,
        now,
        before.as_ref(),
        &mut out,
    )?;
    out.flush()?;
    Ok(())
}

fn write_query(
    command: &str,
    format: Format,
    config: &apt::Configuration,
    packages: &[apt::Package],
    now: DateTime<Utc>,
    before: Option<&apt::Snapshot>,
    mut out: impl Write,
) -> Result<Option<DateTime<Utc>>> {
    let check = (command == "check")
        .then(|| apt::check(config, packages, now))
        .transpose()?;
    if let Some(before) = before {
        anyhow::ensure!(
            apt::configuration()? == *config
                && *before == config.live_snapshot(command == "check", before.manual_only())?,
            "APT inputs changed during the {command}; rerun duo {command}"
        );
    }
    let expires = check.as_ref().and_then(|result| {
        result
            .summary
            .repositories
            .iter()
            .filter_map(|repo| repo.valid_until)
            .filter(|until| *until > now)
            .min()
    });

    let json = format != Format::Text;
    if format == Format::Source {
        source_header(
            &mut out,
            "apt",
            command,
            check
                .as_ref()
                .map_or(packages.len(), |result| result.updates.len()),
        )?;
    } else if json {
        line(
            &mut out,
            &serde_json::json!({
                "schemaVersion": SCHEMA_VERSION,
                "platform": "linux",
                "command": command
            }),
        )?;
    }

    match check {
        Some(check) if json => {
            for update in check.updates {
                line(&mut out, &update)?;
            }
            line(&mut out, &check.summary)?;
        }
        Some(check) => {
            for update in &check.updates {
                writeln!(out, "{}  -> {}", update.package, update.candidate_version)?;
                for source in &update.candidate_sources {
                    writeln!(out, "  {source}")?;
                }
            }
            let summary = check.summary;
            writeln!(
                out,
                "{} newer candidate(s) across {} installed package(s).",
                check.updates.len(),
                packages.len()
            )?;
            writeln!(out, "Checked at {}.", summary.checked_at.to_rfc3339())?;
            for repository in &summary.repositories {
                writeln!(
                    out,
                    "{}  {}/{} package indexes{}",
                    repository.source,
                    repository
                        .indexes
                        .iter()
                        .filter(|index| index.file.is_some())
                        .count(),
                    repository.indexes.len(),
                    if repository.expired { " (expired)" } else { "" }
                )?;
                if let Some(date) = repository.date {
                    writeln!(out, "  Date         {}", date.to_rfc3339())?;
                }
                if let Some(until) = repository.valid_until {
                    writeln!(out, "  Valid-Until  {}", until.to_rfc3339())?;
                }
                for index in repository
                    .indexes
                    .iter()
                    .filter(|index| index.file.is_none())
                {
                    writeln!(out, "  Missing      {}", index.description)?;
                }
            }
            if !summary.complete {
                eprintln!(
                    "duo: incomplete APT check (index coverage: {}, unresolved packages: {})",
                    summary.index_coverage,
                    summary.unresolved_packages.len()
                );
            }
        }
        None => {
            for package in packages {
                if json {
                    line(&mut out, &package)?;
                } else {
                    writeln!(out, "{package}")?;
                }
            }
        }
    }
    Ok(expires)
}

fn source_header(out: &mut impl Write, source: &str, command: &str, count: usize) -> Result<()> {
    line(
        out,
        &serde_json::json!({"schemaVersion":2, "source":source, "platform":"linux", "command":command, "rowCount":count}),
    )
}

fn line(out: &mut impl Write, value: &impl Serialize) -> Result<()> {
    serde_json::to_writer(&mut *out, value)?;
    writeln!(out)?;
    Ok(())
}

fn run_tool(name: &str, args: &[&str]) -> Result<Output> {
    Command::new(name)
        .args(args)
        .env("LC_ALL", "C")
        .output()
        .with_context(|| format!("could not run {name}"))
}

fn tool_text(name: &str, args: &[&str]) -> Result<String> {
    output_text(name, run_tool(name, args)?)
}

fn apt_text(name: &str, args: &[&str]) -> Result<String> {
    let output = run_tool(name, args)?;
    // APT can return success after skipping an unreadable source or pin file.
    let unreadable = String::from_utf8_lossy(&output.stderr)
        .lines()
        .any(|line| line.starts_with("W: Unable to read ") && line.ends_with("Permission denied)"));
    let stdout = output_text(name, output)?;
    anyhow::ensure!(!unreadable, "{name} could not read all of its inputs");
    Ok(stdout)
}

fn output_text(name: &str, output: Output) -> Result<String> {
    if !output.status.success() {
        anyhow::bail!(
            "{name} failed ({}): {}",
            output.status,
            String::from_utf8_lossy(&output.stderr).trim()
        );
    }
    if !output.stderr.is_empty() {
        io::stderr().write_all(&output.stderr)?;
    }
    String::from_utf8(output.stdout).with_context(|| format!("invalid UTF-8 from {name}"))
}

const APT_OPTIONS: &[&str] = &[
    "-o",
    "Dir::Cache::pkgcache=",
    "-o",
    "Dir::Cache::srcpkgcache=",
    "-o",
    "APT::Color=0",
    "-o",
    "APT::Pager=cat",
];
