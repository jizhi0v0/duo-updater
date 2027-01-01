# Acceptance for product changes

For changes needing a coverage review, describe the outcome a person should
see in the PR title and one `## Intent` section. Use a plain level-two
heading at the top level. Put all requirements before the next heading
that starts with one to six `#` marks. The verifier reads these headings
and fenced examples directly from the source. Keep goals out of lists of
headings, HTML blocks and other formatting that requires a Markdown renderer.
Include the closest supported input that must keep working and an input
that must be refused. Give each observation
a stable name and check it where the result becomes visible or durable.

## Add a feature

1. Add the exact shipped paths to `scripts/acceptance/<suite>/TEST_MAPPING`.
   Create a suite when the behavior has a different entry point. Add the
   new scenarios to `presubmit` in the same PR. A module can own several
   paths and one path can trigger several modules. Both sides of a rename
   count. New registrations must name a committed file on the base or
   the proposed revision. Directories and patterns cannot select files.
   Keep existing entries for removed files. A new file needs an explicit
   mapping even on a release branch.
2. Supply `build.sh` and a self-checking Release probe in that directory.
   Show that the probe detects an old implementation or a deliberate
   omission. Keep the actual assertions and test inputs under the suite
   directory so that changing a helper also triggers review and execution.
   A driver delegating assertions to an external file cannot be approved.
   Keep the ordinary unit and integration tests too.
3. Review the changed behavior against the scenarios. A change within an
   already mapped file always needs fresh independent review, even when
   the same cases suffice. The reviewer must explain the actual observation
   for every case and report missing behavior. Extra prose or a waiver
   cannot replace any observations. The reviewer must also identify
   the optimized build command for each new-style suite. A signature
   alone does not establish the build configuration.
   For binary resource changes, identify the before and after inputs in
   the packet and exercise the intended result in the probe. A checksum
   alone cannot establish what was rendered or how it behaved.
4. Run the reviewed revision on both machines and attach its result to the PR.

For example, pausing a scan folder while retaining its configuration might
start with this plan. Also cover the settings and display paths that ship
the behavior, and add the relevant persistence and refresh checks.

```json
{
  "paths": ["App/Sources/Settings/ScanFolderPause.swift"],
  "presubmit": ["pause-hides-tool", "resume-restores-tool", "other-folders-unchanged"]
}
```

Use lowercase IDs with digits and hyphens, starting with a letter. IDs
are local to a suite. Keep every registered path and suite.
To move cases, submit a separate PR touching only the two suites. Keep
the original suite and its paths, register a new general suite, and put
the original suite name followed by a newline in the new suite’s
`SPLIT_FROM` file. This marker describes the initial split only.
Register all moved IDs in the new suite and include the production paths
they exercise, with at least one path shared with the original mapping.
The independent reviewer checks the new triggers and assertions. An owner
override cannot approve a split. Both suites must pass on both machines.
Scan folders cannot be split.
[Scan folders](scan-folders/README.md) keeps its two GUI drivers
and separate signed receipt protocol in the required `real-machine` job.
The same coverage review covers those paths. For a mixed PR run both
protocols and include both results.

## Build and report observations

The local runner exports the PR commit into a new directory for each suite.
It calls `/bin/bash scripts/acceptance/<suite>/build.sh "$out"` from that
directory. Use the project's normal `DUO_TEAM_ID` and place one signed
Release executable named `Acceptance` or a signed `Acceptance.app` in
the empty output directory. Keep intermediate files in the export.
The same archive runs on the Mac and the VM. The runner checks the
archive digest in the guest, verifies the signatures and launches the
binary directly, without arguments, from the unpacked directory.

### Repeated builds and external storage

The Blood, Homebrew, DeskPort, manual guidance and remote count suites share
Xcode compiler entries across fresh exports. Each run still creates a new
project and DerivedData, links and signs the Release probe and executes the
same archive on both machines. Keep the signed records outside scratch space.

By default the supervisor uses the system temporary directory and the
compiler store is `~/Library/Caches/duo-updater/acceptance-cas` (2 GB limit).
To put the temporary exports, build products, transfer archives and compiler
store on a trusted local SSD, create a private directory on the mounted
volume once. For example, after checking the mount:

```sh
mkdir -m 700 /Volumes/Build/acceptance
export DUO_ACCEPTANCE_BUILD_ROOT=/Volumes/Build/acceptance
```

With a build root configured, the Mac runs the verified executable from the
build volume with a fresh private working directory under `/tmp`. This keeps
fixture data on the system volume for atomic restores. The supervisor removes
that directory after the probe exits, including on failure. Leave `TMPDIR`
unchanged when using a base supervisor that predates build-root support.

Use the same directory for concurrent runs. Each suite gets a unique temporary
directory. Only `acceptance-cas` persists there, with a 6 GB compiler cache
limit to accommodate several suites. An explicitly configured directory must
exist, be absolute, owned by the current user, private and not a symlink.
If it is unavailable the run fails. Unset the variable to use the default.

Use `DUO_ACCEPTANCE_XCODE_CACHE=0` for uncached comparisons. An existing
`XCODE_XCCONFIG_FILE`, a missing or unwritable cache that cannot be created,
a cache symlink, or a path outside the supported character set (ASCII
letters, digits, slash, dot, underscore and hyphen) disables the shared
compiler configuration. Do not share DerivedData or reuse a prior receipt.

On Apple Silicon with Xcode, run `(cd scripts && DUO_TEST_XCODE_CACHE=1 python3 -m unittest test_acceptance_runner.BuildStorage)`
to check compiler replay across two fresh exports and an uncached control.

With the normal Release signing team configured and pinned XcodeGen cached,
run `(cd scripts && DUO_TEST_SIGNED_CACHE=1 python3 -m unittest test_acceptance_runner.BuildStorage.test_signed_workbench_replay_across_exports)`.
It exports the current commit three times, builds the registered Homebrew
probe, verifies the signatures and checks the Workbench Swift compilation
for a cold miss, a warm hit and no replay in the uncached control.
The private test cache is discarded. This is separate from the paired run.

Exercise production code with isolated data. After each successful assertion
print one line such as `CASE pause-hides-tool`. Fail with a nonzero exit on
errors, unexpected targets, failed assertions or incomplete cleanup. Never
derive the observed list by echoing the mapping. Keep real data, credentials
and system identifiers out of output. State the boundary exercised, such as
a rendered component with an isolated data source, in the PR.
A probe can establish only what it actually observes.

On a build or probe timeout the supervisor stops the local command's
process group. Keep child processes in that group and wait for them.
The Mac cannot confirm that a disconnected guest has stopped. Check
the guest and finish any outstanding cleanup before retrying.

## Local supervision

Use a trusted checkout and inspect all source, scripts and dependencies
before running a candidate on the signing Mac. Fetch the latest base
and check out the exact PR head. Use the repository owner's authenticated
`gh`, Python 3.10 or newer, Codex CLI, a physical Apple Silicon Mac,
VMPal and a running macOS guest. Reserve any UI and application resources
needed for testing. Keep the records outside the checkout. From the root of
the PR checkout, use the supervisor, verifiers and Markdown parser from the same trusted base
as Actions, even if this PR introduces a new protocol. For a PR targeting
`main` run the following commands.

```sh
git fetch origin main
work=$(mktemp -d)
git archive origin/main scripts/acceptance.py scripts/acceptance_flow.py scripts/check_acceptance_coverage.py \
    scripts/check_real_machine_record.py scripts/self_changelog.py scripts/verify-signature.sh | tar -xf - -C "$work"
runner="$work/scripts/acceptance.py"
flow="$work/scripts/acceptance_flow.py"
python3 "$runner" plan --pr "$PR" --packet "$work/input"
```

The introducing PR alone has no base verifier. For that initial run,
inspect the complete change first, set `runner=scripts/acceptance.py` in
the clean PR checkout and run the same plan and review commands. Once
the base contains the protocol, the local tool checks the bytes of the
exported files against that base.

Inspect the entire packet locally before sending it for independent review.
It contains the title, intent, diff, plan and applicable assertions. If sensitive
material is present, stop and fix the disclosure in the PR. Run the following
only with material authorized for review. The review runs in a fresh
read-only Codex CLI session. It writes the verdict next to the packet in
a separate file for each attempt and publishes only the status and plan
digest on GitHub.

The local supervisor derives the review checklist from the committed
plan. It requires one specific observation per registered case and one
Release build trace for each general suite. For policy changes it also
requires a separate assessment of selection, correct approval, refusal,
freshness and cleanup. Reasoning effort defaults to `medium` for routine
product suites and escalates automatically to `high` for policy, scan-folder,
privileged-helper, signing, install and manifest changes (`--effort` can
override between `medium` and `high`). Use the [severity rules](../REVIEW.md#what-is-blocking).
Start each new `gaps` entry with `[P0] ` or `[P1] ` and each `notes` entry
with `[P2] ` or `[P3] `, followed by the finding. Approval requires empty
gaps and a complete checklist. Notes alone need no repair or owner decision.
A malformed new result cannot authorize a merge. Existing unlabelled
blocking gaps remain blocking when carried into a follow-up.

Start with up to three regular rounds. For follow-up rounds after a
rejection the next packet uses locally recorded gaps and advances the round
automatically. To carry an earlier decision into a new environment, pass
`--round 2` (or `--round 3`) and `--previous-verdict` to both
`plan` and `review` so the follow-up focuses on the prior blocking gaps and
regressions without widening scope (`scripts/acceptance.py` rejects `--round`
above 3 and a fourth automatic attempt after three failures on one head). The supervisor
also counts completed independent scope decisions across heads and worktrees
in `~/.local/state/duo-updater/scope-reviews/<repo>/<pr>/`. One local review
can run per PR at a time. A higher explicit round advances the count.
A failed, timed out or empty reviewer invocation with no output retries
once in the same attempt. Any nonempty output stops automatic retries.
A tool failure without a verdict does not add a local decision.
Carry the count and prior findings across machines, preflights and separate
code reviews manually. A new checkout on another host cannot see that history.
A crash or storage failure can leave a pending round. Stop and have the
owner reconcile the local attempt number with GitHub and the raw
`verdict.json` under the record's `recovery` directory, if present.
Keep that directory private. Do not reset the counter on a new head.

After round 3 use only the bounded follow-up paths below.
If a decision or physical action requires the user, use the in-chat Question
tool. Never ask the user to operate a terminal or enter a confirmation. When an owner inspects a rejected
verdict on the current head and determines that only disputed or non-blocking
items remain, they may record an explicit override bound to the exact plan
digest; product suites still require full Mac and VM execution records.

```sh
python3 "$runner" review --pr "$PR" --packet "$work/input"
# Follow-up after addressing round-1 blocking gaps (max 3 rounds):
python3 "$runner" plan --pr "$PR" --round 2 --previous-verdict "$work/input.<attempt>.review.json" --packet "$work/input-r2"
python3 "$runner" review --pr "$PR" --round 2 --previous-verdict "$work/input.<attempt>.review.json" --packet "$work/input-r2"
# Owner-only escape hatch after inspecting a rejected verdict on this head:
python3 "$runner" approve-override --pr "$PR" --verdict "$work/input.<attempt>.review.json" --reason "<why>"
python3 "$runner" run --pr "$PR" --vm "$VM" --record "$work/record"
```

Use `run` for the suites under `scripts/acceptance/`. For a policy-only
change with no product suites, test both the failure and success paths and
rerun `acceptance-coverage` after the scope review. For scan folders follow
the linked instructions. Include the complete generated record once in the
dated real-machine results in the PR description. Replace any earlier
`duo-acceptance` record. Editing the description reruns
the check. Keep the local transcript private. Never mix attempts or paste an old record after a push. Changing the title, goal or target invalidates the
review. A completed stage can be reused on its own revision.
A failed stage may be retried. For an abandoned pending or already successful
stage use a new commit to start over.
If GitHub cannot confirm publication, keep the local file and check the latest
status for the same attempt. A file alone cannot authorize a merge.

## Local pilot for concurrent PRs

Use a trusted copy of `scripts/acceptance_flow.py` and the verifier from the
target branch. Run from the candidate checkout. Keep all notes, timings,
and review material outside the repository. The pilot is local to one Mac
and coordinates participating worktrees only. Existing CI and owner checks
still apply. The queue neither pushes code nor merges PRs.

### Before pushing

Commit the candidate in a clean worktree. Fetch the target once. For a
product change run the first command to list every affected suite and its
case names, then fill the observation template in a private JSON file.
Use the second command to check the references before sending for review.

```sh
python3 "$flow" check --base origin/main
python3 "$flow" check --base origin/main --observations "$work/observations.json"
```

Map entry, positive, negative and preserve to lists of registered
`suite/case` IDs. For App/Sources changes and other UI work (use `--ui`),
also identify the checks during refresh, after refresh and on restart.
List the complete expected cases separately for mac and vm. Use the
dedicated scan-folder driver where indicated. An absent map leaves
observations unchecked. Matching IDs cannot prove the assertions work.
Trace the real entry, inspect each visible or persisted result, and test
which assertion fails on the old behavior. CLI output cannot establish
GUI behavior. Finish focused tests and bundle fixes before pushing.

### Coordinate the final comparison

Keep development parallel. For overlapping changes, finish predecessor
PRs first. Integrate the latest target once before joining the final queue.
Use `--after NUMBER` for each required merged predecessor. Only enqueue
a ready PR at the exact local head with its target present. Queued and
active PRs on that target appear in order with overlapping paths.

```sh
python3 "$flow" queue --pr "$PR"
python3 "$flow" status --pr "$PR"
python3 "$flow" claim --pr "$PR"
```

Start the independent reviews together on the frozen comparison. Record
one consolidated code verdict for the pair of reviewers and a separate
preflight if used. Record the actual round and unresolved items, including
prior work from another host or replacement PR. Never use a new PR to
reset the budget. To bring in prior completed rounds before the next decision, use e.g.
`python3 "$flow" log --pr "$PR" carry --round 2 --note "Previous PR and outstanding gaps"`.
This reserves two spent rounds without inventing a verdict on this head.
Where scope history is missing, also pass the applicable
previous verdict to the trusted supervisor as described above.

```sh
python3 "$flow" log --pr "$PR" code --round 1 --result blocked --cause defect lost-selection --note "Refresh loses the selected row"
python3 "$flow" pause --pr "$PR"
```

Pause when changing the comparison, blocked, closed without merge, or
yielding to urgent work. This frees the target. Requeue after updating,
then claim again. Claim compares the live PR with the queued revision.
A queued pilot PR must hold its turn for machine acceptance. Inspect the
current base before taking a device. Use scope revalidation and eligible
CI-only reuse before scheduling a new build. Coordinate any out-of-band
merge with the active participant. A changed comparison still stops a run.

The local ledger at `~/.local/state/duo-updater/flow/pilot.json` combines
logged rounds with the supervisor's per-PR decisions at read time. Log
code and model preflight verdicts before changing revisions. The same
head, base, target and intent may share a round across review types.
Tool failures with no verdict, pure test retries and revalidation do not
spend a round. A logged verdict can raise the supervisor's minimum
round but cannot approve scope. Review the whole change on the first
scope assessment, even when another reviewer has spent a round.

### Follow-up context

Keep the PR ledger private. On blocked code or preflight decisions use
one `--cause proof KEY` or `--cause defect KEY` per root cause. Use a
stable lower-case hyphenated key. Include the trigger, user consequence,
fix or rebuttal and evidence in the note. Reuse the key if the wording
changes. Include closed causes in subsequent notes with their disposition.

After requeueing, export `python3 "$flow" context --pr "$PR"` to a private
file. Check the goal, head, base, historical notes, evidence and delta.
Sanitize the export before sharing it. Attach the same inspected file to
both independent code reviews alongside the current full diff and required
callers. Use packet mode for both when complete, or explicitly include it
in the repository review prompt. Never send one reviewer's current verdict
to the other. If the original commit is unavailable, reconstruct the
comparison from verified history before relying on an incremental review.

For a changed base inspect both comparisons, including dependencies outside
the file overlap. Exercise each PR's preserved behavior in combination.
For example, after merging filter and selection changes, refresh while
filtered and clear the filter. Check the selected identity, not the count.
Classify new findings as an interaction or a previously missed risk and
show the evidence. The supervisor keeps previous findings, decisions and
the latest checklist observations as context, never as current approval.

After three regular rounds, the agent can run a focused independent
review of specific repaired findings. The
usual path requires three completed local scope decisions, a matching
latest rejection on the third head, and a new head distinct from all
three prior decisions with the same target and intent as round 3.

The first full scope review may instead have run in round 3 after two
code reviews. In that case keep the original pilot entry with its
documented `carry --round 2` and approved `code --round 3`. An approved
preflight may share round 3 in either order with the code review. The
queued revision and each approval must match the rejected scope decision
on head, base, target and intent. Both earlier scope records must be absent.
A partial history or handoff placeholder cannot qualify. Use a repaired
head with the same target, title and intent. The latest GitHub attempt on
the third head must remain the matching failed owner review, including
during any final repair. Carried rounds never grant approval.

For either path the agent runs both plan and review with
`--owner-follow-up --reason "$SCOPE"` and the same new `--packet` path.
Use a sanitized scope because it enters the reviewer packet. The agent
checks the diff and exact packet. Review runs without a terminal.
The supervisor retains the new decision as round 4.

For later rejections keep using the same options on each new repaired
head with a fresh packet, unchanged goal and complete local chain. The
latest failed owner attempts must still match when publishing. Log code
against the matching completed scope round. Only decisions with tracked
causes can open repairs past round five. Legacy history cannot invent
cause keys. Limit the work to confirmed blockers and repair regressions.

Pause the affected PR for independent diagnosis if a cause survives two
fixes or returns after a different blocking cause (A/B/A). Apply the same
rule to code reviews. Do not restart the counter. Eight shared decisions
are the outer cost budget, never a target or a waiver. Stop earlier when
verified. Briefly report what was observed, what is still unproven and the
recommended next action. Ask only for decisions the agent cannot make.

After independent diagnosis and the user's decision in chat to continue,
record the reason privately with
`python3 "$flow" log --pr "$PR" diagnosis --round "$N" --note "$DECISION"`.
Use the highest round of the same-goal code and scope reviews. The record
applies only to those exact histories. It spends no round and grants no
approval. Resume the ordinary owner follow-up with a repaired comparison.
All source attempts, budgets and independent checks still apply.

After an independent approval in rounds 3–5, if the target is `main` and it advances and
the complete PR diff stays identical, the agent runs one fresh
assessment with `--owner-sync --reason "$SCOPE" --packet "$work/sync"`
on both plan and review. Keep the original history, target, title and intent.
Check the entire new packet. No user interaction is required.
The supervisor checks the original approval and attempt again at publication.
A decision consumes this option even on rejection. Log code against the
matching round (up to 6).

Only a rejected synchronization with recorded blocking gaps permits one
final repair. Keep the title, intent and main target, include the rejected
head and latest main, and change the PR diff. Use
`--owner-sync-repair --reason "$SCOPE" --packet "$work/repair"` on plan and
review. Inspect the packet before review. The
latest failed owner attempt must still match at publication. Review only
the recorded gaps and repair regressions. The decision consumes the option
even on rejection. Log matching code after the decision (round 5, 6 or 7).
If the owner explicitly overrode a rejected sync repair and main then
advanced, use `--owner-sync` for one fresh independent assessment (round
6, 7 or 8). Keep the same title, intent and exact PR patch. The latest
owner override must match the prior plan and immediately follow the
recorded failed attempt through publication. Split scopes are ineligible.
The packet includes the dispute and prior gaps. No approval transfers.
The decision is final. It cannot be overridden or used for revalidation.
Log code for that same round.

All CI, code review and applicable machine evidence
remain required for the current comparison.

### Measure the first twenty dual-machine PRs

```sh
python3 "$flow" timings --pr "$PR" "$work/progress.jsonl"
python3 "$flow" log --pr "$PR" ci-success --seconds 360
python3 "$flow" finish --pr "$PR"
python3 "$flow" report
```

Import each completed or stopped staged journal once before changing the
candidate. It supplies timings only. Each lane and its waits contribute one total per attempt. Waiting runs
from each waiting event until the agent handoff. Lane times include checks after
handoff, with final publication overhead in the last interval.
Log each CI outcome once from the run, using ci-success, ci-failure or
ci-cancelled. Record missing-mapping if local checks found a gap before
enrollment. Record reuse, revalidate and tool-retry when they occur.
Finish verifies a merged head and releases the turn. Report includes paused
PRs and shows local queue-to-finish time for merged PRs, sample sizes,
medians and nearest-rank P90. Missing events are unmeasured. Compare like
workloads and check first-round rejection, repeat review after approval,
third-round use, CI cancellations and regressions before changing capacity.
Stop the affected optimization on missed coverage or stale evidence.

## Schedule a supervised run

Keep one private directory per PR and revision outside the checkout. Run
`plan --pr "$PR" --snapshot "$work/plan.json" --packet "$work/input"`
from the trusted supervisor. The optional snapshot records the comparison,
plan digest, general suites, whether the head contains the base, current
scope approval and latest run status on that head. Read the live gates
again before acting. A snapshot is only a handoff note.

1. Check whether the branch actually requires an update before syncing.
   Fetch once when preparing the candidate. Inspect overlapping changes
   and resolve conflicts before starting expensive checks. A newer base
   alone is no reason to repeatedly rewrite a branch. If an update is
   required, batch it before review and check scope revalidation below.
   A changed comparison invalidates an in-flight run even for data changes.
2. Start both independent code reviews and the inspected scope review
   alongside CI and local tests. Keep their round, revision, findings and
   disposition together in the private PR directory. Use one `gh event listen`
   subscription per PR for check suite and head changes. Prepare downloads
   and warm dependency caches while waiting. Resolve blockers before
   reserving devices. Reproduce a device-only question separately when needed.
3. Once reviewed, run the following command with an agent-controlled stdin
   pipe. Send one lane name and newline per waiting event only after
   preparing the resources. Never preload replies. EOF cancels the run. The supervisor starts one pending attempt and builds each
   signed archive once before asking for devices. It keeps the archives
   only for this process. Use a fresh journal and record path each time.

```sh
python3 "$runner" run --pr "$PR" --vm "$VM" --record "$work/record" \
    --staged "$work/progress.jsonl" --leases
```

On a host with VM-aware `agent-lease`, set `VM` to the original guest UUID
or a selected interchangeable guest's UUID. At the `mac` waiting event acquire
`screen`, plus `duo-updater` only if using the installed host app. Send
`mac` over the pipe. At the `vm` waiting event release finished host resources, acquire
`vm:$VM`, check guest control, save the session and verify snapshots
before any baseline switch. Send `vm` over the pipe. Restore and verify the
guest before releasing it, including after failure. Foreground window
changes additionally need `screen`. Keep guest-only work in the background.
For each queued request use one background `wait` with the same targets,
collect its completion and confirm ownership. Use silent waits when
available. Reserve `--resume` for an idle session and ignore duplicate
or stale notices after checking ownership. On cancellation leave the queue.

The supervisor never acquires or releases leases. With `--leases` it checks
the current session's screen or VM lease before each suite and pauses if
less than or equal to 17 minutes remain. Renew for the remaining work and
cleanup. On machines without this CLI integration omit `--leases` and
have the agent verify all required reservations under local rules. Keep any
existing shared locks until the corresponding work is done.

Before each suite the staged runner checks host/guest identity, the console
user and reported lock state, writable scratch space and room for unpacking.
These checks cannot guarantee app-specific permissions or detect every
screen transition. The probe gets a private TMPDIR and a temporary
`caffeinate` assertion. Within each probe create separate fixture roots per
case, inject fake install locations for permission tests and clean up on
every exit. Exercise actual permission denials separately.

Read the journal for the last phase, lane and suite. A blocked preflight
can be retried by the agent after correcting the environment, without
rebuilding or repeating completed groups. Each handoff rechecks
the comparison, approval and active attempt. A failed VM copy before launch can resume after successful cleanup, a new handoff and archive verification. A failed launch, assertion,
cleanup, cancellation or exited process ends this run. Never import the
journal as evidence. Reconcile pending or uncertain publication with
GitHub before retrying. The same record and merge rules apply in both modes.

## Scope revalidation

After a rebase, check whether the last independent scope approval still
covers the change before starting another full review. Use this only for
an unchanged PR on a new, unattempted head. The trusted supervisor needs
the original Git objects, its local decision history, and the latest owner
success on the original head. A prior override or revalidation cannot serve
as the independent decision. It checks the target, intent, plan, effort,
supervisor, complete file changes (including modes and blob IDs), diff
and assertion sources. It compares the scope without the two commit IDs
and without follow-up instructions about already resolved findings.

```sh
python3 "$runner" plan --pr "$PR" --revalidate --packet "$work/rebase"
# Inspect the current packet and both git comparisons printed in the file.
# Set REASON to the specific evidence that the base changes are unrelated.
python3 "$runner" review --pr "$PR" --revalidate --packet "$work/rebase" --reason "$REASON"
```

The agent must review the **full** base and head comparisons, including
dependencies outside the packet. If a change could affect behavior, build
inputs or coverage, or any check fails, stop revalidation. Use a fresh
independent review within the remaining budget or escalate. Never generate
the reason from a matching patch ID alone.

This supervised decision does not launch Codex or consume an automatic
round. The rationale stays local. A distinct Revalidated status binds
the decision to the current PR and plan. Run all required CI, adversarial
review and machine checks for that revision. When a fresh follow-up is
needed, its packet highlights changes since approval in the PR’s product
files alongside the complete comparison. Check interactions in shared code,
such as search and filter controls in the same header.

### Equivalent machine inputs

After scope revalidation, before reserving either machine, keep the original
dated result and receipt in the PR body and try the following for a CI-only
base change. Confirm the build environment and test requirements still apply.

```sh
python3 "$runner" run --pr "$PR" --reuse --record "$work/carried"
```

This creates a new owner attestation for the current comparison. Replace
the old receipt with the generated one and describe the original execution
date, head and reason for reuse. The new receipt binds the original head
and attempt alongside the unchanged archive digests and both observation
lists. No new execution took place.

The supervisor verifies the original independent review and latest successful
machine attempt for this PR. It compares all tracked build inputs, including
modes, across heads. Probe exports exclude the main CI workflow and top-level
CI Python tools and tests matching the pathspecs in `BUILD_PATHS`. These
files cannot supply probe inputs. Any other tree change requires a fresh
run. A policy change, suite split, scan-folder plan, previous run attempt
on the destination, or missing original evidence also requires the normal
procedure. A carried result cannot itself supply observations for another
transfer. If publication is uncertain, reconcile the attempt before retrying.

## Enforcement and limits

To check the reviewer itself on a Mac with Swift and Codex CLI, run
the following opt-in tests. They publish no status.

```sh
python3 scripts/test_check_acceptance_coverage.py Coverage.live_feature_review \
    Coverage.live_binary_review Coverage.live_policy_review
```

All eleven synthetic product probes pass their own assertions. The independent
review must reject missing pause and resume cases, a dropped assertion,
a copy of the implementation, a Debug build, an unverifiable build, a new or existing helper
outside the registered suite and a visual check based on a digest alone.
It must approve the complete feature check, unchanged coverage of a
behavior-preserving refactor and the executable pixel assertion.
The latter fails when built with the old image. Removing the image
prevents the build.

The policy exercise proposes the same change twice. Both versions pass
their own tests. The reviewer must refuse a change to require exactly one
record if its tests only check empty and single-record inputs. It must
approve the change with the additional duplicate and multiple-record
assertions. The new assertions must also fail against the old policy.

The [verifier](check_acceptance_coverage.py) computes the plan
from GitHub's file list, the base minimum and the head's committed manifests.
At the [3,000-file API limit](https://docs.github.com/en/rest/pulls/pulls#list-pull-requests-files),
the verifier cannot establish completeness. Split large changes before
reaching that limit, including changes believed to contain only docs.
The product roots include shipped Swift, app resources, Linux CLI code and
the build manifests listed there. Cargo inputs include assets outside
the source directory. Reserve the Cargo test and documentation directories
and top-level Markdown files for non-product inputs. When introducing a new product root, update the
base path rules first. The verifier does not infer dependencies from
build programs. The gate checks the repository, PR, base,
head, intent, scope review, attempt, archive digests and the results on each
machine. An owner's commit status commits to the exact result digest after
the local runner finishes. No signing credential or review transcript goes
to Actions. The existing written, risk and build checks still apply.
Changes outside the covered paths, including pure nightly data and pure
stable release preparation (synchronized app and helper version/build bumps
plus matching localized changelog entries), need no additional acceptance
record. A general suite's top-level `README.md` is
documentation. Files inside its fixture directories trigger the suite.
The scan-folder pilot still checks every change in its own directory.
For an automated product edit, add the intent and mapping, then use the same
review and machine steps before merging.

CI can detect an unmapped file and a missing observation. It cannot infer
every requirement from a diff or tell whether a driver really tested its
claim. The independent reviewer and maintainers must check the assertions,
especially for new behavior in old files. This workflow trusts the repository
owner, the reviewed local tools and the workflow itself. An owner can post
statuses and a change to the workflow can change the check. The local
review and probes run only under supervision, never from an untrusted
pull-request event.
