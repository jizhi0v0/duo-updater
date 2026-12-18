# Scan folder acceptance pilot

This is a local, supervised check of the behavior introduced by #2460. The
required `real-machine` job also checks two signed results for changes to the
folder picker, shared folder lookup or pilot itself. The normal real-machine
record is still required. A branch prefix or a prose waiver cannot replace a
missing result here.

## Run a reviewed revision

Use a dedicated macOS test account with no custom scan paths, a physical
Apple Silicon Mac and a running macOS VMPal guest. Review the exact PR
revision, including the build scripts, before executing it. This builds
signed Release products on the Mac. Never
run arbitrary PR code on a signing machine. Run from the clean PR head with
the project's normal signing team set in `DUO_TEAM_ID`. Use an
Accessibility-enabled terminal on the Mac and reserve both screens. No guest
Accessibility permission is needed.

Use an English test VM with no custom scan folders, Workbench large enough
to show the sidebar and the Folders page unobstructed. Set the X coordinate
of the test app's menu extra in VMPal's default 1280-wide view. The runner
checks popover ownership before using the window button. If OCR, focus,
layout or fixture selection is ambiguous, fix the environment and rerun.

Use the personal repository owner's authenticated `gh` session. The runner
posts a pending commit status to that PR head before building, then a success
or failure status. First remove any earlier receipt lines from the description
and wait for the required `real-machine` check to fail on this head. After
registering a new attempt the runner reruns that job and verifies the block
again before it builds. Run only one attempt at a time. You can retry a
failed attempt on this head. After a success, reuse its two receipts or
push a new revision to test again. An interrupted attempt stuck in pending
also requires a new revision. Posting a status cannot revoke an already
green Actions job.

```sh
python3 scripts/scan-folders/run.py --pr "$PR" --vm "$VM" --menu-x "$MENU_X"
```

The runner exports the commit, builds once, checks signatures, and verifies
the executable hashes again in the guest. It uses isolated state directories
and a temporary entry in the real Settings preference. Workbench still
checks for updates on first open. This can change the last check time,
caches and notification history, and can send update notifications.
The runner disables automatic installation for its own process. Leave the
controls alone until it exits. If interrupted during the physical Mac
lane, the supervisor waits for the driver to clean up and rejects the run.
Both lanes require the default-location control, the
actual folder picker, CLI inventory, Workbench search, exclusions, window
reopen, process restart and removal with the executable left intact. The
fixture contains version banners that the scanners read without executing.
Choosing an app to diagnose a disabled Add button cannot turn a failure into
a pass.

## Submit the results

After both lanes pass, copy only the two signed HTML comment lines to the PR,
alongside a dated summary. Keep build logs, machine details and screenshots
private. Editing the description reruns the required check. A new head or a
failed retry needs a fresh pair.

The verifier reads the two latest commit statuses for this PR's context. Both
must come from the repository owner. The first registers a single-use public
key, and GitHub assigns its ID to the attempt. The second must confirm that
same attempt passed. Both signed results must match the repository, PR, head,
attempt, app and CLI. An incomplete or failed attempt supersedes earlier
success. The workflow only reads statuses.

The verifier comes from the base revision once present. The initial PR
exercises the candidate verifier. This pilot trusts the repository owner,
the reviewed runner and the workflow. It cannot prevent an owner from
forging results or a PR from rewriting its own workflow. Independent
enforcement would require a separately controlled required check.
The pilot does not certify other features.
