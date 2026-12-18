# Scan folder acceptance pilot

This is a local, supervised check of the behavior introduced by #2460. The
required `real-machine` job also checks two signed results for changes to the
folder picker, shared folder lookup or pilot itself. The normal real-machine
record is still required. A branch prefix or a prose waiver cannot replace a
missing result here.

## Run a reviewed revision

Use a dedicated macOS test account with no custom scan paths, a physical
Apple Silicon Mac and a running macOS VMPal guest. Review the exact PR
revision, including the build scripts,
before executing it. This builds signed Release products on the Mac. Never
run arbitrary PR code on a signing machine. Run from the clean PR head with
the project's normal signing team set in `DUO_TEAM_ID`. Use an
Accessibility-enabled terminal on the Mac and reserve both screens. No guest
Accessibility permission is needed.

Use an English test VM with no custom scan folders, Workbench large enough
to show the sidebar and the Folders page unobstructed. Set the X coordinate
of the test app's menu extra in VMPal's default 1280-wide view. The runner
checks popover ownership before using the window button. If OCR, focus,
layout or fixture selection is ambiguous, fix the environment and rerun.

```sh
python3 scripts/scan-folders/run.py --pr "$PR" --vm "$VM" --menu-x "$MENU_X"
```

The runner exports the commit, builds once, checks signatures, and verifies
the executable hashes again in the guest. It uses isolated state directories
and a temporary entry in the real Settings preference. Workbench still
checks for updates on first open and may write the last check time and
caches. The runner disables automatic installation and update notifications
for its own process. Leave the controls alone until it exits.
Both lanes require the default-location control, the
actual folder picker, CLI inventory, Workbench search, exclusions, window
reopen, process restart and removal with the executable left intact. The
fixture contains version banners that the scanners read without executing.
Choosing an app to diagnose a disabled Add button cannot turn a failure into
a pass.

## Register a run

The operator reads the single-use public key directly from the trusted local
run. A repository administrator sets the Actions variable
`DUO_SCAN_FOLDERS_PUBLIC_KEY` to that key. Never source it from a PR. Only
copy the two signed HTML comment lines to the PR, alongside a dated summary.
Keep build logs, machine details and screenshots private. Replacing the
variable invalidates previous runs on recheck. This pilot supports one
registered run at a time. A new head or failed retry needs a fresh pair.

The verifier checks the repository, PR number, head, run ID, executables,
lane and outcome. It reads the base revision's verifier once present. The
initial PR exercises the candidate verifier. The repository variable and
the workflow are trust boundaries. This pilot cannot stop an administrator
from replacing the key or a PR from rewriting its own workflow. Protecting
the verifier independently would require a separately controlled required
check. The pilot does not certify other features.
