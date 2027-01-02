import Foundation
import DuoKit
import DuoUpdaterCore

// Before anything else, while this is the only thread: `duo … <&-` would
// otherwise hand every child process no stdin at all. See the function.
ChildProcess.ensureStandardInputIsOpen()
// Before any command can ask GitHub: every request to its API passes the
// rate-limit gate, so a spent budget is waited out, not asked again
// (`GitHubRateLimitGate`).
GitHubRateLimitGate.activate()

// duo — the command line face of DuoUpdater.
//
// Links the real `DuoUpdaterCore`, so every command runs the same code the
// menu-bar app does — the same sources in the same order, the same install
// policy, the same ignore and skip rules. A disagreement between `duo` and the
// app is a bug, not a difference of opinion.

let usage = """
usage: duo <command> [options]

commands:
  list          What is installed, without touching the network: apps, and the
                command-line tools the app's CLI tab lists.
  check         What has an update, and how it would be applied.
  remote        Read a Linux device over SSH or explicitly synchronize its CLI.
  install       Apply updates, through the same engine the menu-bar app uses.
  restart       Quit and relaunch apps whose running copy is stale.
  ignore        Hide an app from update checks. unignore undoes it.
  skip          Hide the version currently offered. unskip undoes it.
  backups       List the restore points, put one back, move them to the
                backup disk, or check that they are still intact.
  storage       Where DuoUpdater keeps things on this Mac and how big each part
                is; clear the caches.
  doctor        Whether this machine can actually install anything, and what
                is missing if not.
  claude-code   Every Claude Code install (native, npm, pnpm, bun), whether it
                is behind its own channel, and the command a one-click update
                would run. Runs nothing.
  requests      What DuoUpdater itself put on the network: which hosts, what
                for, and what it cost.
  events        The same activity as raw NDJSON, one event per line, for piping
                into jq or anything that draws.
  verify        Sweep the recipes against their live endpoints and report the
                ones that can no longer do their job.
  verify-install
                Download every installer the recipes resolve and check it the
                way an install would, without installing anything.
  diff          What changed between two releases of an app, below the version
                number: signing, entitlements, helpers, files, source paths,
                localization, Electron packages.
  triage        Ask a model why the flagged recipes broke, and check its answer
                against the captured response before anyone reads it.
  reconcile     Turn a verify report into GitHub issues — one per broken recipe,
                closed automatically when it heals.
  autofix       Prepare a draft pull request for a broken changelog recipe, when a
                model's proposal passes every gate. Pushes and merges nothing.
  help          Show this message. So do --help and -h after any command.

list / check options:
  [<app>…]            Which apps or command-line tools, resolved as an install
                      path, then a bundle id, then a name prefix — an app's name,
                      a tool's (uv, Deno), or a package's or toolchain's
                      (mcp-remote, rustup). `list` reads no verdicts, so there a
                      tool is named by its path or its tool name only. An
                      ambiguous prefix is an error, never a guess. Omit for all
                      of them. For a Homebrew formula use its full name or
                      qualify it with brew/ (for example brew/aliyun-cli).
  --json              One JSON object per line, so a slow check streams. The
                      first line names the schema version.
  --all               Include apps that are already up to date (implied by list).
  --include-hidden    Include apps you ignored or whose version you skipped.
  --refresh-testflight
                      Ask TestFlight to reload its data first. Its data otherwise
                      only refreshes while the Mac is idle, so a machine in use can
                      be hours behind. This runs a hidden background copy of
                      TestFlight and closes it again: nothing takes the foreground,
                      and a TestFlight you already have open is left alone. It may
                      make TestFlight queue its own automatic updates, exactly as
                      opening TestFlight yourself would. Not started when this run
                      could not read the result: TestFlight detection off, or no
                      Full Disk Access — the menu-bar app's rule.
  --source <names>    Only apps answered by these sources, comma-separated:
                      sparkle, homebrew, vendor, github, "app store", toolbox,
                      testflight. `check` only — `list` asks no source, so it has
                      nothing to filter on. Leaves the command-line tools out:
                      none of them has a source by these names.
  --github-token-env <name>
                      Use a GitHub token from this environment variable for this
                      command. Skips saved credentials. Available for check.

  Both read the menu-bar app's own settings — same sources, same order, same
  ignore and skip lists — so a disagreement between duo and the app is a bug.
  `check` exits 1 when anything has an update, an app or a command-line tool,
  so `duo check && …` is usable in a script.

Remote Linux:
  duo remote list --host user@host [--source apt|dnf5|fingerprints] [--identity FILE] [--json]
  duo remote check --host user@host [--source apt|dnf5] [--identity FILE] [--json]
      Supply --existing /absolute/path for an installed copy or --manifest FILE
      for the exact build selected by the local package manifest.
      Use list --source fingerprints to match files in the remote ~/.local/bin
      against the verified local catalog. A newer signed catalog takes precedence.
      For the bundled fallback, --manifest looks beside the manifest and
      --existing looks in DuoUpdater.app in /Applications or ~/Applications.
      The installer remains unknown.
  duo remote sync --host user@host --manifest FILE [--identity FILE] [--json]
      Upload and verify only the CLI selected by the manifest.


  Command-line tools are listed after the apps with their path, and, from
  `check`, their latest version. One whose update the app holds back says why
  and prints the command the app hands out to copy; so does one whose update
  needs an administrator password. Without --all, `check` shows the tools with
  an update or without a verdict. --json rows for tools carry `tool` in place
  of `bundleID`; the schema line says version 2.

install options:
  [<app>…] | --all    Which apps or command-line tools. Resolved like check's.
                      --all means every update you would see in the app, the
                      command-line tools' included; a named app is installed
                      even if you had hidden it.
  --dry-run           Print the plan and stop. Exits 1 if there is work.
  --yes               Don't ask. Required when stdin isn't a terminal, so a
                      script never has consent assumed for it.
  --github-token-env <name>
                      Use a GitHub token from this environment variable for this
                      command. Skips saved credentials.
  --route <names>     Only updates that would take these routes, comma-separated:
                      homebrew, installer, vendor, sparkle. A filter, NOT an
                      override — the route follows from the source, and forcing a
                      different one is how you install a build from the wrong
                      channel. Apps only: no command-line tool takes these
                      routes, so naming any leaves the tools out.
  --json              One JSON object per line, after a schema line — one row
                      per plan item, whether it installed or not. `outcome` is
                      installed, openedInstaller, skipped, declined, or failed;
                      `applied` says whether the bundle on disk actually changed.
                      A command-line tool's row has `tool`, `name` and `path` in
                      place of `app`. Formula previews with --dry-run carry
                      `outcome` planned and `applied` false.

  App Store updates are refused, not attempted: that route needs the privileged
  helper or the Accessibility API, neither of which a standalone binary has.
  An update that replaces the app with the vendor's rewrite, or a major version
  that may need a new license, is left out of --all and --yes, as the app
  leaves it out of Update All: name the app without --yes, and duo asks before
  installing it.
  Holds a machine-wide lock, so it exits rather than swapping a bundle while the
  menu-bar app is installing.

  A command-line tool is updated by its own tool's update command — the one its
  row's Update button runs in the app — after the apps, one at a time, with the
  command's output on stderr. A failure prints the tool's own last line and its
  exit status. Not run, and printed with the app's reason and the command to run
  yourself: an update the app holds back, and one that needs an administrator
  password (duo never asks for one). Like the app, it holds no lock for these.

restart options:
  <app>…              Which apps. Resolved like check's. There is no --all: most
                      installed apps are not running, and "restart everything"
                      has no safe meaning.

  Quits gracefully — an app with unsaved work stays up and is reported rather
  than forced. An app that was in the foreground comes back to the foreground;
  one that was buried stays buried.

ignore / unignore / skip / unskip options:
  <app>…              Which apps, resolved like check's.
  --json              Machine-readable form.

  These are the only commands that write the app's preferences. skip records the
  version being offered now, so it runs a check first; a newer release than the
  skipped one still surfaces. The running menu-bar app re-reads both lists as
  soon as they change, so there is nothing to restart.

backups options:
  list                Every stored restore point: app, version, when, size,
                      and which disk it's on.
  restore <app>       Put a backed-up bundle back over the installed one.
  sync                Move backups still on this Mac onto the backup disk.
  verify              Re-check every stored backup against what was recorded
                      for it. Exits 1 if any is damaged.
  disks               Every place a backup could be: this Mac, every disk ever
                      adopted as a backup destination (connected or not), and
                      any disk found holding our marker that was never adopted.
  probe <path>        What a folder could do as a backup store — filesystem,
                      free space, largest file it can hold, write speed.
                      Writes nothing and changes no setting.
  --deep              verify only: unpack each archive on the disk and compare
                      the whole bundle, not just the archive's digest. As slow
                      as a restore, and needs room for one.
  --yes               Don't ask before overwriting.
  --json              Machine-readable form.

  The signature check, retention and atomic swap all live in BackupStore, which
  this calls unmodified — nothing here loosens them. Like the app's own
  restore, it does not refuse when the target is running; it restores and tells
  you to restart. A shared bundle id (Android Studio's channels, Thunderbird
  stable/esr) is ambiguous for a restore and is refused rather than guessed.

  Backups are readable from every disk that is currently connected and carries
  our marker, not only the one new backups are written to. When the disk being
  written to isn't connected, list and verify say so on stderr and report what
  is on this Mac and any other backup disk that's connected, rather than
  reporting nothing.

claude-code options:
  --json              One JSON object per install.
  --path <p,…>        Also look at these paths, comma-separated: a launcher, a
                      binary, or an `@anthropic-ai/claude-code` package directory.
                      A bare binary is only reported if Anthropic signed it.

  Exits 1 when any install is behind its channel. An update is offered only
  while Claude Code's own auto-update is on, and only through the installer
  that put it there.

doctor options:
  --json              Machine-readable form of the same report.

  Also names apps that cannot be copied into the backup store, so you know
  before you update them that there is no way back. Walks the bundles of apps
  you do not own, which takes a couple of seconds.

  Exits 3 when App Management is not granted, since that is the permission the
  in-place install routes need and the one nobody guesses.

storage options:
  [list]              Every place DuoUpdater writes on this Mac, grouped as in
                      Settings › Storage, with its size and path. The default.
  clear               Empty the caches: release note images, Homebrew formula
                      icons and duo's own cache. Not the menu-bar app's web and
                      download cache, which the app holds open — clear that in
                      Settings › Storage. Backups, history, release notes and
                      settings are never touched.
  --json              Machine-readable form: one row per item, every path.

requests options:
  [summary]           Totals by purpose and by host. The default.
  recent [<n>]        The raw tail of the log: time, purpose, status, bytes,
                      address, host and path. Defaults to 50.
  reset               Discard the ledger.
  --all-clients       Also count requests `duo` made. Off by default — a
                      `duo verify` sweep is ~150 diagnostic requests, and folding
                      those into the totals misreports what the background
                      updater actually costs.
  --json              Machine-readable form.
  --yes               Don't ask before reset.

  Query strings are never recorded (a vendor activation key rides in one), and
  neither are headers or bodies. Two things it cannot see: Homebrew and the App
  Store fetch their own bytes, and our own Sparkle self-update downloads through
  the framework's session — that one is booked from the appcast's declared size
  and marked as declared rather than measured.

events options:
  --since <when>      ISO-8601 instant, or a relative 30m / 6h / 7d. Default 24h.
  --limit <n>         Newest n events. Default 200.
  --kind <name>       Only this event kind (today: request).
  --host <host>       Only this host.
  --purpose <name>    versioncheck, changelog, changelogimage, catalog, install,
                      selfupdate, other.
  --client <app|cli>  Only the menu-bar app's events, or only duo's.
  --filter <query>    The Requests tab's own syntax, e.g.
                      'host:api.github.com status:problems took>5s'.
                      Keys: host: app: purpose: status: client: size> took>;
                      bare words match host and path; a repeated key is OR.
                      Narrows to request events, so the install ledger drops out.
  --status            Where the store is, how big, what it covers, what it keeps.

  Every filter runs in SQL against an index, so narrowing is cheaper than
  dumping and filtering afterwards. Rows come out exactly as stored — the
  payload is not re-encoded through this binary, which matters because duo is
  installed separately from the app and is often the older of the two.

verify options:
  --only <text>       Restrict to recipes whose bundle id or recipe id contains
                      <text> (so `--only beta` selects every beta channel).
                      Comma-separated for several. Without it every registry
                      below is swept (~150 requests, about 3 minutes).
  --vendor            Sweep only the vendor probe recipes.
  --github            Sweep only the GitHub release rules.
  --changelog         Sweep only the changelog recipes.
  --appstore          Sweep only the Mac App Store probe cases.
  --feed              Sweep only the SparkleFeedCatalog addresses and the
                      per-channel feeds of the channel bindings. Asks each
                      feed's newest download for one byte (Range: bytes=0-0),
                      reading at most that, to see that it is still served.
  --mygo              Sweep only the MyGo apps' feeds (MyGoFeedCatalog): each
                      resolves to a complete release, its archive is still served
                      (one byte, as --feed asks), and the smallest signed file —
                      usually a patch of a few hundred KB — still verifies against
                      the key the installed app carries.
  --pkgarch           Sweep only the declared hostArchitectures of the packages
                      the pkg install route hands to macOS's installer. Reads
                      each package's xar table of contents by HTTP range rather
                      than downloading it (~200 KB for the whole route), and
                      reuses the install URLs the vendor sweep resolved — so on
                      its own it has none and reports every package as skipped.
                      Watches for drift, NOT installability: the declaration is
                      the vendor's claim, not the payload's slices (#415).
  --coverage          Report only the apps that link a changelog page but have
                      no recipe to structure it, and are not in the list of
                      accepted gaps (ChangelogCoverage.acknowledged). Checks
                      an audited stable feed for native notes before declaring
                      a missing recipe.
  --samples           Print the fetched body sample for each flagged recipe —
                      what you need to re-derive a broken pattern.
  --no-installed      Don't cross-check against locally installed apps. Implied
                      on a machine where nothing is installed (i.e. CI).
  --github-token-env <name>
                      Use a GitHub token from this environment variable.
  --baseline <path>   Read and update the run-to-run baseline (version history,
                      failure streaks, issue numbers). Without it every sweep is
                      judged in isolation and nothing is remembered.
  --report <path>     Write the findings as JSON.
  --markdown <path>   Write the findings as Markdown.
  --max-concurrency N Hosts probed in parallel (default 4). One request at a
                      time per host regardless.
  --allow-stale-binary
                      Sweep even though this `duo` was not built from the
                      checkout it is standing in. Refused by default: the
                      recipes are compiled in, so such a sweep reports on the
                      rules in the binary rather than the ones in your tree and
                      looks entirely normal doing it. `make cli` is the fix.
  --source-digest     Print what the sources in this checkout hash to and exit.
                      What `scripts/build-cli.sh` records beside the binary so
                      the check above has something to compare against.

verify-install options:
  --only <text>       Restrict to recipes whose bundle id or recipe id contains
                      <text>. Comma-separated for several. Without it every
                      vendor/GitHub installer and audited public Sparkle or
                      Electron feed is
                      resolved and, unless left out as unchanged (see
                      --full), downloaded; meant for a hosted runner.
  --github-token-env <name>
                      Use a GitHub token from this environment variable.
  --report <path>     Write the results as JSON.
  --markdown <path>   Write a summary as Markdown.
  --identities <path> Read and update what each installer was when first seen:
                      bundle id, Team, Sparkle key, architectures. A download
                      that differs is a warning, and the recorded identity is
                      kept until someone edits or deletes the entry. A file
                      that cannot be read stops the run.
  --baseline <path>   Read and update failure streaks and issue numbers, as for
                      verify. Keep it apart from verify's: the two run on
                      different machines.
  --findings <path>   Write the results in verify's report format, for
                      `duo reconcile --report`. Ids are install:<recipe id>.
  --full              Download every installer. Without it, when --identities
                      and --baseline are both given, an installer whose
                      resolved version and URL match the last one read, and
                      whose last outcome was clean (no warning, failure or
                      open issue), is not downloaded and reports as skipped —
                      unless the identities file records no full pass in the
                      last 7 days, which makes the run full by itself. A full
                      run without --only records itself there.
  --max-concurrency N Hosts downloaded from in parallel (default 3). One
                      download at a time per host, each deleted once read.
  --allow-stale-binary
                      As for verify.

  Each download goes through the install route's own steps — published
  digests, unpacking, code signature — and is reported with the identity the
  install gates would compare against an installed copy: bundle id, Team ID,
  architectures, OS floor. Nothing is installed, and nothing installed is read.

diff options:
  <old> <new>         Two releases, each an .app, .zip, .dmg or .pkg. Archives are
                      unpacked into a temporary directory the way an install would
                      unpack them, read, and removed; a .dmg is mounted read-only.
                      Nothing is installed and nothing is written beside the inputs.

  For investigating an update, not for judging one. Every line is a real
  difference in the bytes, and the report prints beside each section the ways
  that difference is known to mislead: source paths come from logging and
  assertions, so a path that disappears usually means logging changed; a
  localization key missing from the binaries proves nothing; bundler hashes and
  code signature files change on every build. Ends with where the time went,
  phase by phase, for each side.

triage options:
  --report <path>     The JSON written by `duo verify --report`. Required.
  --baseline <path>   Used only to read failure streaks — never written.
  --out <path>        Where to write the suggestions. Required.
  --model <id>        Overrides the agent's model (default is declared in
                      .opencode/agent/duo-triage.md).
  --variant <effort>  Provider reasoning effort, e.g. max, high, minimal.
  --max-calls N       Hard cap on model calls in one run (default 6).
  --budget N          Seconds after which no new call is started (default 900).
                      A call already under way is left to finish, so the step
                      can overrun by up to one call. Findings it never reached
                      stay flagged and are picked up next sweep.
  --dry-run           List what would be asked about, call nothing.

  Runs opencode with no tools, in an empty temporary directory, and re-runs every
  proposed pattern through the app's own extractor before reporting it. A sweep
  with more than 30 actionable findings is treated as an outage and skipped.

reconcile options:
  --report <path>     The JSON written by `duo verify --report`. Required.
  --baseline <path>   The same baseline `verify` updated. Required — it holds the
                      issue numbers, so without it every run opens duplicates.
  --triage <path>     Optional suggestions from `duo triage`, folded into issue
                      bodies behind a collapsed, clearly-labelled block.
  --dry-run           Print what would happen and touch nothing.

  Uses the `gh` CLI, so it authenticates the same way you do locally and picks
  up GITHUB_TOKEN on a runner. Never opens more than 10 issues in one sweep.

autofix options:
  --issue N           The recipe-broken issue this answers. Required.
  --recipe <id>       That issue's recipe id, exactly. Required: the report may
                      hold others, since `verify --only` matches by substring.
  --report <path>     The JSON written by `duo verify --report`, for that recipe.
                      Required.
  --baseline <path>   Read for the last good count and version. Required; never
                      written.
  --worktree <path>   A git worktree to build and test in, created on first use
                      and reset to origin/main on every attempt. Required.
  --out <path>        Where a passing attempt writes pr.json and body.md.
                      Required; nothing is written there otherwise.
  --model <id>        The model `claude -p` uses (default claude-sonnet-5-5).

  Run by .github/workflows/recipe-autofix.yml, which opens the draft. Changelog
  findings only, and only "no entries extracted" or "entry count collapsed". The
  model, through `claude -p` with no tools, proposes values (source, entry and
  item patterns) and this writes them; a new source must stay on its host. The
  change passes only when the extractor reads the fresh page, the goldens change
  in those fields alone, the parser generation moves with its pin, `make test`
  passes and `duo verify --only` is clean.

exit codes:
  0  no recipe-level problems
  1  at least one recipe is degraded, broken for 2+ consecutive sweeps, or
     pointed at an endpoint that has been unreachable on 3+ consecutive sweeps
     spanning at least 5 days (see Baseline.isInfraReportable — the wall-clock
     half is the one that matters; the sweep count only keeps a runner that was
     off for a week from retiring a host on two observations)
  2  usage error
"""

// `--help` and `-h` are answered before parsing, because `Args` refuses a
// leading dash as a subcommand: `duo --help` never reaches the switch below, and
// `duo verify --help` parses as a `verify` run carrying a flag nobody reads —
// which is to say the full ~150-request sweep.
if CommandLine.arguments.dropFirst().contains(where: { $0 == "--help" || $0 == "-h" }) {
    print(usage)
    exit(0)
}

// Before anything parses an argument: the backup store has to be pointed at the
// disk the user chose in the app, and this is the one place no command can skip.
Settings.configureBackupStore()
Settings.configureGitHubSignIn()

guard let args = Args(CommandLine.arguments) else {
    print(usage)
    exit(2)
}

// Assigned by every branch, called only after the command line has been checked
// over — see the `unrecognised()` call below. Building the options and running
// them are deliberately two steps so that a typo costs nothing.
let run: @Sendable () async -> Int32

func suppliedGitHubToken(_ variable: String?) -> String? {
    do {
        return try Settings.githubToken(fromEnvironmentVariable: variable)
    } catch {
        die(String(describing: error), code: 2)
    }
}

switch args.subcommand {
case "list", "check":
    var options = Check.Options()
    options.queries = args.operands
    options.json = args.has("json")
    options.includeHidden = args.has("include-hidden")
    options.refreshTestFlight = args.has("refresh-testflight")
    // `list` is the offline inventory, so "everything" is the only sensible
    // default; `check` shows what needs doing unless asked for the rest.
    options.checkForUpdates = (args.subcommand == "check")
    if options.checkForUpdates {
        options.githubTokenOverride = suppliedGitHubToken(args.value("github-token-env"))
    }
    options.all = args.has("all") || args.subcommand == "list"
    options.sources = args.list("source")
    // `list` never asks a source anything, so every row's source is unknown and
    // the filter would silently match nothing. Rejected rather than quietly
    // returning an empty list, which reads as "you have no Sparkle apps".
    if !options.sources.isEmpty && !options.checkForUpdates {
        die("--source needs a source to have answered; use `duo check --source …`", code: 2)
    }
    // Same shape as `--source` above: `list` prints on-disk versions and asks
    // nothing, so a refresh cannot change a single character of its output — and
    // this one is not merely useless, it starts an app the user did not start.
    if options.refreshTestFlight && !options.checkForUpdates {
        die("--refresh-testflight only changes what a check can see; use `duo check --refresh-testflight`", code: 2)
    }
    run = { [options] in await Check.run(options) }

case "remote":
    let operands = args.operands
    let host = args.value("host")
    let identity = args.value("identity").map { URL(fileURLWithPath: $0) }
    let existing = args.value("existing")
    let source = args.value("source")
    let manifest = args.value("manifest").map { URL(fileURLWithPath: $0) }
    let json = args.has("json")
    if let problem = args.unrecognised() { die("\(problem)", code: 2) }
    guard operands.count == 1, let action = RemoteLinuxCommand.Action(rawValue: operands[0]),
          let host, (existing == nil) != (manifest == nil),
          action != .sync || (manifest != nil && source == nil) else {
        die("use `duo remote list|check --host HOST --existing PATH|--manifest FILE` or `duo remote sync --host HOST --manifest FILE`", code: 2)
    }
    if source == "fingerprints" && action != .list {
        die("use `duo remote list --source fingerprints` to list matching files", code: 2)
    }
    let destination: RemoteLinuxClient.Destination
    do {
        destination = try .init(host: host, identityFile: identity)
    } catch {
        die(error.localizedDescription, code: 2)
    }
    run = {
        await RemoteLinuxCommand.run(action, client: RemoteLinuxClient(destination: destination),
                                     existing: existing, manifest: manifest, source: source, json: json)
    }

case "install":
    var options = Install.Options()
    options.queries = args.operands
    options.all = args.has("all")
    options.dryRun = args.has("dry-run")
    options.assumeYes = args.has("yes")
    options.json = args.has("json")
    options.githubTokenOverride = suppliedGitHubToken(args.value("github-token-env"))
    switch Install.routes(named: args.list("route")) {
    case .success(let routes): options.routes = routes
    case .failure(let failure): die(failure.description, code: 2)
    }
    run = { [options] in await Install.run(options) }

case "restart":
    var options = Restart.Options()
    options.queries = args.operands
    run = { [options] in await Restart.run(options) }

case "ignore", "unignore", "skip", "unskip":
    guard let action = Visibility.Action(rawValue: args.subcommand) else {
        die("unknown command '\(args.subcommand)'\n\n\(usage)", code: 2)
    }
    var options = Visibility.Options(action: action, queries: args.operands)
    options.json = args.has("json")
    run = { [options] in await Visibility.run(options) }

case "backups":
    // Which operation the operands name is worked out inside `run`, not here.
    // Other branches also refuse before the gate at the bottom — `--source`,
    // `--route`, and triage's required flags — but they refuse a value the user
    // typed after the flag they named. This is the only one that refuses an
    // *operand*, and an operand is where a mistyped flag's value lands: before
    // this, `duo backups --timeout 5` answered "unknown backups operation '5'",
    // blaming a `5` nobody typed on its own and never naming `--timeout`.
    let operands = args.operands
    let json = args.has("json")
    let assumeYes = args.has("yes")
    // Read here and not inside the closure: `Args.unrecognised()` treats a flag
    // it was never asked about as one this subcommand does not accept.
    let deep = args.has("deep")
    run = {
        let operation: Backups.Options.Operation
        switch operands.first {
        case "list", nil:
            operation = .list
        case "restore":
            guard operands.count == 2 else {
                die("backups restore needs exactly one app\n\n\(usage)", code: 2)
            }
            operation = .restore(app: operands[1])
        case "sync":
            operation = .sync
        case "verify":
            operation = .verify(deep: deep)
        case "disks":
            operation = .disks
        case "probe":
            guard operands.count == 2 else {
                die("backups probe needs exactly one folder\n\n\(usage)", code: 2)
            }
            operation = .probe(path: operands[1])
        case let other?:
            die("unknown backups operation '\(other)'; expected "
                + "list, restore, sync, verify, disks or probe", code: 2)
        }
        var options = Backups.Options(operation: operation)
        options.json = json
        options.assumeYes = assumeYes
        return await Backups.run(options)
    }

case "storage":
    let operands = args.operands
    let json = args.has("json")
    run = {
        let operation: Storage.Options.Operation
        switch operands.first {
        case "list", nil:
            operation = .list
        case "clear":
            operation = .clear
        case let other?:
            die("unknown storage operation '\(other)'; expected list or clear", code: 2)
        }
        guard operands.count <= 1 else {
            die("storage takes one operation, list or clear\n\n\(usage)", code: 2)
        }
        var options = Storage.Options(operation: operation)
        options.json = json
        return await Storage.run(options)
    }

case "requests":
    let operands = args.operands
    let json = args.has("json")
    let allClients = args.has("all-clients")
    let assumeYes = args.has("yes")
    run = {
        let operation: Requests.Options.Operation
        switch operands.first {
        case "summary", nil:
            operation = .summary
        case "recent":
            // A bare `recent` means the default window; a number after it means
            // that many. Anything else is a typo, and guessing at one is how a
            // `duo requests recent 5o` silently becomes the default.
            if operands.count > 1 {
                guard let limit = Int(operands[1]), limit > 0 else {
                    die("requests recent takes a positive count, got '\(operands[1])'", code: 2)
                }
                operation = .recent(limit: limit)
            } else {
                operation = .recent(limit: 50)
            }
        case "reset":
            operation = .reset
        case let other?:
            die("unknown requests operation '\(other)'; expected summary, recent or reset", code: 2)
        }
        var options = Requests.Options(operation: operation)
        options.json = json
        options.allClients = allClients
        options.assumeYes = assumeYes
        return await Requests.run(options)
    }

case "events":
    var eventOptions = Events.Options()
    if let since = args.value("since") {
        guard let parsed = Events.parseSince(since) else {
            die("--since takes an ISO-8601 instant or a relative 30m / 6h / 7d, got '\(since)'",
                code: 2)
        }
        eventOptions.query.since = parsed
    } else {
        // A default window rather than none: this command exists to be piped, and
        // an unbounded default turns one screen into the whole retained history
        // the first time somebody runs it bare.
        eventOptions.query.since = Date().addingTimeInterval(-24 * 3600)
    }
    // A NEGATIVE limit is not a small window, it is no window at all: SQLite reads
    // `LIMIT -5` as "no upper bound", so `duo events --limit -5` printed the entire
    // retained history — the opposite of what `--limit` documents, and of why the
    // default window exists. `ArgParser` refuses only a non-integer, and `-5` does
    // not begin with `--`, so it arrives here as the flag's value. (`duo requests
    // recent` already refuses a non-positive count.)
    if let requested = args.int("limit") {
        guard requested > 0 else { die("--limit must be a positive number of rows", code: 2) }
        eventOptions.query.limit = requested
    } else {
        eventOptions.query.limit = 200
    }
    eventOptions.query.kind = args.value("kind")
    eventOptions.query.host = args.value("host")
    if let purpose = args.value("purpose") {
        guard let parsed = RequestPurpose.allCases.first(where: {
            $0.rawValue.lowercased() == purpose.lowercased()
        }) else {
            die("unknown purpose '\(purpose)'; expected one of "
                + RequestPurpose.allCases.map(\.rawValue).joined(separator: ", "), code: 2)
        }
        eventOptions.query.purpose = parsed
    }
    if let client = args.value("client") {
        guard let parsed = RequestClient(rawValue: client.lowercased()) else {
            die("unknown client '\(client)'; expected app or cli", code: 2)
        }
        eventOptions.query.client = parsed
    }
    if let filter = args.value("filter") {
        let parsed = RequestQuery.parse(filter)
        // An unrecognised key would otherwise widen the dump while looking like
        // it narrowed it — the same failure the window prints in orange.
        if !parsed.ignoredKeys.isEmpty {
            die("unrecognised filter: \(parsed.ignoredKeys.joined(separator: ", "))", code: 2)
        }
        eventOptions.filter = parsed
    }
    eventOptions.showStatus = args.has("status")
    let events = eventOptions
    run = { await Events.run(events) }

case "doctor":
    let json = args.has("json")
    run = { await Doctor.run(json: json) }

case "claude-code":
    var claudeCode = ClaudeCode.Options()
    claudeCode.json = args.has("json")
    // Split by hand: `args.list` lowercases, and a path is case-sensitive.
    claudeCode.userPaths = (args.value("path") ?? "").split(separator: ",").map(String.init)
    let claudeCodeOptions = claudeCode
    run = { await ClaudeCode.run(claudeCodeOptions) }

case "verify":
    // Answered before any option is read: this prints what the sources here hash to and
    // exits, and `scripts/build-cli.sh` stores the answer beside the binary it installs.
    if args.has("source-digest") {
        run = { SourceStamp.printDigest() }
        break
    }
    var options = VerifyOptions()
    options.githubToken = suppliedGitHubToken(args.value("github-token-env"))
    options.only = (args.value("only") ?? "")
        .split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
    options.showSamples = args.has("samples")
    options.allowStaleBinary = args.has("allow-stale-binary")
    options.useInstalled = !args.has("no-installed")
    if let concurrency = args.int("max-concurrency") {
        options.hostConcurrency = max(1, concurrency)
    }
    // Naming any registry narrows to exactly those; naming none sweeps all.
    // `Registry.swept`, not `allCases`: `install` is `duo verify-install`'s, and as
    // a flag here it would parse and then select nothing at all.
    let selected = Registry.swept.filter { args.has($0.rawValue) }
    if !selected.isEmpty { options.registries = Set(selected) }
    options.baselinePath = args.value("baseline").map { URL(fileURLWithPath: $0) }
    options.jsonPath = args.value("report").map { URL(fileURLWithPath: $0) }
    options.markdownPath = args.value("markdown").map { URL(fileURLWithPath: $0) }
    run = { [options] in
        if let token = options.githubToken { ChangelogService.setExplicitGitHubToken(token) }
        return await Verify.run(options)
    }

case "verify-install":
    var options = InstallVerifyOptions()
    options.githubToken = suppliedGitHubToken(args.value("github-token-env"))
    options.only = (args.value("only") ?? "")
        .split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
    options.allowStaleBinary = args.has("allow-stale-binary")
    if let concurrency = args.int("max-concurrency") {
        options.hostConcurrency = max(1, concurrency)
    }
    options.jsonPath = args.value("report").map { URL(fileURLWithPath: $0) }
    options.markdownPath = args.value("markdown").map { URL(fileURLWithPath: $0) }
    options.identitiesPath = args.value("identities").map { URL(fileURLWithPath: $0) }
    options.baselinePath = args.value("baseline").map { URL(fileURLWithPath: $0) }
    options.findingsPath = args.value("findings").map { URL(fileURLWithPath: $0) }
    options.full = args.has("full")
    let installVerifyOptions = options
    run = { await InstallVerify.run(installVerifyOptions) }

case "triage":
    guard let report = args.value("report"), let out = args.value("out") else {
        die("triage needs --report <path> and --out <path>\n\n\(usage)", code: 2)
    }
    var triage = TriageOptions(
        reportPath: URL(fileURLWithPath: report),
        baselinePath: URL(fileURLWithPath: args.value("baseline") ?? "verify/baseline.json"),
        outPath: URL(fileURLWithPath: out),
        projectDir: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
    triage.model = args.value("model")
    if let variant = args.value("variant") { triage.variant = variant }
    if let cap = args.int("max-calls") { triage.maxCalls = max(0, cap) }
    if let budget = args.int("budget") { triage.budget = TimeInterval(budget) }
    triage.dryRun = args.has("dry-run")
    // Copied so the closure captures a value rather than the mutable local above.
    let triageOptions = triage
    run = { await Triage.run(triageOptions) }

case "reconcile":
    guard let report = args.value("report"), let baseline = args.value("baseline") else {
        die("reconcile needs --report <path> and --baseline <path>\n\n\(usage)", code: 2)
    }
    let reconcile = Reconcile.Options(
        reportPath: URL(fileURLWithPath: report),
        baselinePath: URL(fileURLWithPath: baseline),
        triagePath: args.value("triage").map { URL(fileURLWithPath: $0) },
        dryRun: args.has("dry-run"))
    run = { await Reconcile.run(reconcile) }

case "autofix":
    guard let report = args.value("report"), let baseline = args.value("baseline"),
          let worktree = args.value("worktree"), let out = args.value("out"),
          let issue = args.int("issue"), let recipe = args.value("recipe") else {
        die("autofix needs --issue, --recipe, --report, --baseline, --worktree and --out\n\n\(usage)", code: 2)
    }
    var autofix = AutofixOptions(
        reportPath: URL(fileURLWithPath: report),
        baselinePath: URL(fileURLWithPath: baseline),
        issue: issue,
        recipeID: recipe,
        projectDir: URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
        worktreePath: URL(fileURLWithPath: worktree),
        outDir: URL(fileURLWithPath: out))
    if let model = args.value("model") { autofix.model = model }
    let autofixOptions = autofix
    run = { await ChangelogAutofix.run(autofixOptions) }

case "diff":
    // Operands only, so a stray flag is left for `unrecognised()` below to name.
    let operands = args.operands
    run = {
        guard operands.count == 2 else {
            die("diff needs exactly two releases: duo diff <old> <new>", code: 2)
        }
        return await DiffCommand.run(old: operands[0], new: operands[1])
    }

case "help":
    print(usage)
    exit(0)

default:
    die("unknown command '\(args.subcommand)'\n\n\(usage)", code: 2)
}

// Nothing has run yet: every branch above only reads flags and builds options.
// A flag no branch read is a typo, and a typo that parses as "absent" is how
// `duo verify --githubb` turns a one-recipe check into the whole sweep.
if let problem = args.unrecognised() {
    die("\(problem)\n\ntry `duo \(args.subcommand) --help`", code: 2)
}

// The commands that change the machine run under `SignalGate`: SIGINT, SIGTERM
// and SIGHUP stop them after the current step instead of killing `duo` — and
// with it the pipe a running `brew` writes to. Every other command keeps the
// default and dies at once. The status is 128 + the first signal's number when
// one arrived.
let status = SignalGate.handles(subcommand: args.subcommand, operands: args.operands)
    ? await SignalGate.process.run(run)
    : await run()
// The store batches its writes, and a CLI process exits long before the
// coalescing timer would fire. Only when something was actually recorded: a
// command that touched no network should not open a database just to close it.
if EventStore.hasRecorded { await EventStore.shared.flush() }
// Same shape, same reason: the GitHub validator store coalesces its writes over
// two seconds, and a `duo check <app>` is gone in milliseconds — without this
// its memos would never reach disk and every run would fetch unconditionally.
// Guarded like the event store: a command that never built a checker should
// not load the file just to write it back.
if GitHubConditionalCache.hasShared { await GitHubConditionalCache.shared.flush() }
exit(status)
