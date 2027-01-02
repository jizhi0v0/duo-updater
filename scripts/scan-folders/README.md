# Scan folder acceptance pilot

This is a local, supervised check of the behavior introduced by #2460. The
required `real-machine` job reads [TEST_MAPPING](TEST_MAPPING) and requires
every listed scenario on **each** of Mac and VM when either mapped product
file or the pilot changes. Renames count on both sides. The [existing rules for
written records](../../REVIEW.md#records-in-the-pr-description) still apply
to product code. Neither a branch prefix nor a written waiver can supply
a missing scenario.

## What runs

The mapping defines the minimum independently of the two drivers. The
supervisor signs a case only after its driver reports that observation
and both drivers exit cleanly. A process exit code alone supplies no cases.

| Scenario | Observation |
| --- | --- |
| `initial-absence` | The default tool is present and the custom path is absent from the CLI and Workbench. |
| `add-folder` | Settings accepts a directory with no app inside and saves it. |
| `cli-discovery` | The CLI reports the exact two paths and versions. |
| `live-discovery` | The original Workbench query finds the custom copy while Settings is in front. |
| `exclude-nested` | Searching the nested directory finds no row. |
| `exclude-unrelated` | Searching the unrelated executable finds no row. |
| `window-reopen` | Closing and reopening Workbench preserves the matching row. |
| `process-relaunch` | A fresh process finds the same custom copy. |
| `cli-removal` | Only the default copy remains in the CLI after removal. |
| `live-removal` | The two-copy query drops to the default copy without a focus refresh. |
| `file-preserved` | The removed executable is still executable with the original bytes. |
| `restore-preferences` | The original scan-folder preference is restored after cleanup. |

Keep new assertions in both drivers next to the operation they verify.
Add their identifiers to the mapping. The verifier rejects a PR that removes
an existing case or product path from the base mapping. This is a scoped
pilot. Unmapped product files still follow the usual repository rules.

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
checks popover ownership before using the window button. If VMPal misreads
the filename or omits the version, the runner uses macOS Vision on a
temporary crop of that row. It requires the exact path suffix and version
and discards the image locally. If the number above the CLI tab is missing
from full-screen OCR, it reads the title and number together from an
unobstructed native crop. The sidebar text and positions must match before
and after that read. A changed query or row requires a fresh observation.
A single-copy result cannot show both copies. If OCR, focus, layout or
fixture selection is ambiguous, fix the environment and rerun.

Both drivers read the test process's CLI refresh events from the local
macOS unified log. They wait for the opening focus scan to settle, then
require a folder-change run and no intervening Workbench focus
refresh. A missing log, a background Settings window or an unexpected
refresh fails the run. No system log is attached to the PR.

Use the personal repository owner's authenticated `gh` session. The runner
posts a pending commit status to that PR head before building, then a success
or failure status. First remove any earlier receipt lines from the description
and wait for the required `real-machine` check to fail on this head. After
registering a new attempt the runner reruns that job and verifies the block
again before it builds. Run only one attempt at a time. You can retry a
failed attempt on this head. After a success, reuse its signed records or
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
controls alone until it exits. If interrupted during either lane, the
supervisor waits for the driver to clean up and rejects the run.
Both lanes require the default-location control, the
actual folder picker, CLI inventory, Workbench search, exclusions, window
reopen, process restart and removal with the executable left intact. The
fixture contains version banners that the scanners read without executing.
Choosing an app to diagnose a disabled Add button cannot turn a failure into
a pass.

## Exercise missing coverage

To check enforcement, first run the command above with `--negative-control`.
This deliberately omits `exclude-nested` and `window-reopen` on the Mac,
and `cli-discovery` and `exclude-unrelated` in the VM. It always fails.
On a draft, submit the resulting partial records explicitly as a drill.
Require CI to name the four missing observations on the right machines.
Clear the records, wait for the missing-evidence check, and run normally.
An incomplete run cannot be combined with results from another attempt.

## Submit the results

After both lanes pass, copy all signed v2 HTML comment lines to the PR,
alongside a dated summary. Keep build logs, machine details and screenshots
private. Editing the description reruns the required check. A new head or a
failed retry needs a fresh set.

The verifier reads the two latest commit statuses for this PR's context. Both
must come from the repository owner. The first registers a single-use public
key, and GitHub assigns its ID to the attempt. The second must confirm that
same attempt passed. Each signature binds the repository, PR, head, attempt,
app and CLI hashes, machine, scenario and outcome. The verifier compares
the complete set of machine and scenario pairs. It rejects old aggregate
records, duplicates, unknown cases and inconsistent builds. The workflow
only reads statuses.

The verifier comes from the base revision once present. The initial PR
exercises the candidate verifier. This pilot trusts the repository owner,
the reviewed runner and the workflow. It cannot prevent an owner from
forging results or a PR from rewriting its own workflow. Independent
enforcement would require a separately controlled required check.
The pilot does not certify other features.
