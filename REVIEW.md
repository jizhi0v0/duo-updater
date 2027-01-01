# Review instructions

Read by Codex code review through the root `AGENTS.md`, and by other AI reviewers that look for a root `REVIEW.md`. Official GitHub review is optional, as described in `.github/codex-review.md`. These checks draw on pull requests and [workflow experiments](bench/workflows/).

## What is blocking

Classify each confirmed finding by the consequence on a supported input.
Only **P0 and P1** block a merge. Prefix each finding with its level and
cite the changed lines, trigger, guard or missing observation, and outcome.
Use the same test for misleading instructions that someone would act on.

| Level | Consequence | Example |
| --- | --- | --- |
| P0 | Data loss, broken trust or authorization, secret exposure, or a write to the wrong target, even on a rare path | A corrupt backup evicts the recoverable copy (#2768). |
| P1 | A crash, wrong core result, material regression, failure of the PR's primary goal, or missing or ineffective mandatory proof | An actual build update is reported as current (#1904). |
| P2 | Limited, recoverable impact outside the main goal, or missing nonessential test variants | A stale hint remains after a successful relaunch (#721). |
| P3 | Optional improvement with no behavior impact | A historical build number in a comment needs correction (#1382). |

A stale hint is P1 if fixing it is the PR's primary goal. If following it
overwrites the wrong copy, that is P0. For missing evidence, name the
required boundary and the incorrect implementation that would still pass.
A refusal message alone cannot prove zero writes (the P1 evidence gap fixed in #2835).
An observed update to the wrong tool is P0. Once the guard and its outcome
are covered, another equivalent spelling is P2.

For code reviews, use BLOCK only for confirmed P0/P1, PASS when the review
is complete with at most P2/P3, and INCOMPLETE when a required input or
review is unavailable. Verify disagreements against the actual path and
keep both verdicts. Group findings by cause. Keep actionable P2 notes
brief and omit P3 by default. Neither warrants another round, a fix as a
merge condition, or an owner decision. Skip style, naming, optional
refactors, speculation and pre-existing problems. Mark unchecked external
claims **unverified**. All required checks and records still apply.

## Follow-up reviews

Use the PR's stated intent, affected production behavior and required checks
to decide what blocks this PR. Carry forward only concrete P0/P1 findings.
Do not reopen advisory notes without new evidence of a blocking consequence.

Use one stable cause key per trigger, violated requirement and user
consequence. Distinguish a demonstrated defect from missing proof. Record
the counterexample, disposition and supporting observation even when the
suggestion was disproved. Keep current reviewers independent.

Recheck prior blockers and repair regressions. Reopen a resolved issue
only with new evidence. For a newly found P0/P1 explain the missed path.
On a sync distinguish an interaction with upstream from a prior omission.
Test the combined candidate against both PRs' expectations, especially
shared state, callbacks and guards in different files. Unrelated changes
do not invalidate evidence by themselves. Follow the [progress and
freshness rules](scripts/acceptance.md#follow-up-context). Stop when verified.
There is no fixed number of repair rounds. Pause for an in-chat decision
on recurring causes or a substantive disagreement. A scope approval
does not resolve a code blocker, and code approval cannot certify coverage.

## Checks by changed behavior

Use these examples selectively. For each finding, show the triggering input,
the path through the actual guards and the observable consequence. Resolve
ambiguous expectations such as rounding or whitespace before calling a
difference a defect.

Before applying a suggestion, verify it against the code or a focused test.
If the evidence contradicts the suggestion, explain why. After a fix, check
both the counterexample and the behavior that must keep working.

- **Discovery and routing.** Compare two copies with the same visible version
  but different build, track or package owner. Can a stable fallback displace
  an installed versioned cask? Check the selected asset and notes as well as
  the version. For an unknown track or changed signer, verify the evidence
  authorizing that exact path. For folder scans, try an unrelated executable
  with the right filename and a nested copy outside the selected depth.
- **Install accounting.** Let the offer change between scan and recheck, even
  with the same marketing version. Compare the attempted build, on-disk
  result and history. Check a successful process exit with unchanged files.
  Where the installer owns shutdown, check receipt freshness, old processes
  and the user's relaunch preference independently.
- **Shared parsers and record keys.** Try an old sibling command, a missing
  value followed by another flag, and a malformed occurrence followed by a
  valid one. Try a combining mark immediately after a delimiter (for example
  U+003A followed by U+0301). Check that lookup and cleanup agree on the
  exact key and never fall through to a same-name item of another kind.
- **Preview and cleanup.** Compare files and indexes before and after a
  read-only operation. Include sidecars and compare reported bytes with the
  specified scope. Check that the measurement itself leaves the source alone.
- **Live UI.** Open a menu, change the list order or selection by refreshing,
  then activate the item. Verify that the original target is still used or
  the action is safely unavailable. Check dismissal and the next click.

## Guards and conditions

- **Trace a guard's condition to where it is set.** A `guard`/`if` in the right place and direction still does nothing if the flag it reads is only set on a path the default configuration never takes, or only *looks* equivalent to the fact it stands for.
- **Compared values must come from the same moment.** One value read live from disk and the other from an earlier scan snapshot will disagree during a batch.
- **A count is not a set.** A check described as "nothing may disappear" that compares counts passes when one item leaves and another arrives.

## Tests that cannot fail

- **A test for a guard must fail when the guard is removed.** Watch for fixtures that return early before reaching the condition under test, and for fixtures that feed both branches the same input so both verdicts match.
- **Timing tests must first assert that the fixture was found.** "The fast path is fast" and "returned nil immediately because the fixture no longer decodes" pass the same way.
- **No wall-clock upper bounds in the core suite.** It runs in parallel in one process, so a duration measures the pool, not the code. Assert an ordering or an observable state instead.
- **Compare sets of names, not totals.** "Declared vs executed" totals cancel out under `.disabled()` and parameterized tests.
- **Harnesses that watch processes must prove something changed.** `NSWorkspace.shared.runningApplications` never refreshes in a process that doesn't run a run loop, so "no change" can be a stale snapshot.

## Swift and Foundation

- **`String(describing:)` escapes nested strings.** For a `String` inside an `Optional`, array, enum payload or struct field it uses the debug description (`\"`). A regex containing quotes silently never matches that text.
- **`FileManager.replaceItemAt` can replace and then throw.** It throws when it can't delete the replaced item (for example a `uchg` file), after the swap has happened. Decide whether the swap happened from file identity (inode), not from whether the path exists.
- **`try?` on cleanup hides the failures that matter.** A delete that fails on a `uchg` file leaves the directory behind, and `createDirectory(withIntermediateDirectories: true)` then succeeds on it.

## Cancellation

- **Once an install passes its commit point, everything after it runs to the end.** The swap and the steps after it (re-reading the version, reopening the app, settling the rollback point) run inside `InstallCommit.run`, or under a caller that shields the whole item. Code after the commit point that still runs in the cancelled task has its `.terminateChild` reads refused and its `try? Task.sleep` returning at once: a finished update is reported as failed, or a quit app is never reopened.
- **Before the commit point, an install writes only into its own workDir, the resumable-download store, the backup store or the install journal.** A cancel cleans up by deleting the workDir and returning permits and space reservations; anything written elsewhere is left behind.
- **A `try? await Task.sleep` in a loop must check `Task.isCancelled` on every pass.** Once the task is cancelled the sleep throws at once and `try?` swallows it, so the loop spins. `NoSwallowedCancelSleepsTests` enforces this under `Install/` and `CLITools/`; a site that cannot spin carries `// cancel-ok: <reason>`.
- **A child killed on cancel (`.terminateChild`) must write only inside the workDir.** Teardown signals the child's pid only, so grandchildren survive, and so do files it writes elsewhere: BinaryDelta writes its per-file diffs into `NSTemporaryDirectory()`, which ignores `TMPDIR`, so it stays `.runToCompletion`.

## Update sources

- **Every request that reads a latest version sets `URLRequest.versionFeedCachePolicy` on the request itself.** Without it URLCache can return an old body without sending a request: no error, and the row says "up to date". The session configuration's policy is not the one that applies.
- **GitHub's `/releases` list is not guaranteed newest-first.** Taking the first release whose tag matches a pattern can return a lower version.
- **Conditional update endpoints answer a "no update" sentinel for the current version.** A probe or test that only replays "I'm on the latest" proves nothing; it must go from an old version to a new one.
- **Probe scripts must decode the body before concluding anything.** Servers can send gzip regardless of `Accept-Encoding`; `URLSession` decodes it and Python's `urllib` does not. "The page has no version string" drawn from compressed bytes is wrong.

## Acceptance scope

For [mapped behavior](scripts/acceptance.md), verify that the registered
scenarios and assertions cover the changed user behaviors required by the PR's
intent and diff. Check that each required observation maps to a real assertion
in the suite (not a weakened check, substitute implementation, external helper,
Debug build, or digest-only binary check). Use `[P0]` or `[P1]` in `gaps` and
`[P2]` or `[P3]` in `notes`. A note cannot replace a required observation.
Pure stable release preparation (synchronized app/helper version-build bump
plus matching localized changelog entries) uses the deterministic verifier
without unrelated machine suites. Never accept a duplicate count or the PR
author's summary in place of the machine records.

## Records in the PR description

- **Product changes require a dated `## Real-machine result (YYYY-MM-DD)` in the PR description.** Check the results against the actual change, including refactors. The prose check in `scripts/check_real_machine_record.py` reads only the written record. No written exemption can replace the coverage review or the required Mac and VM observations.

- **Scan folders require every [mapped scenario](scripts/scan-folders/TEST_MAPPING) on both Mac and VM for this PR head.** Check the [pilot protocol](scripts/scan-folders/README.md). Trace each signed case to an actual observation. A CLI-only record can miss a failure in the App’s own defaults domain.

- **A high-risk change needs a local adversarial review on record, and it must cover the risks the PR raises.** `scripts/check_adversarial_review.py` lists them (process-control, data-loss, privilege, trust, secrets, untrusted-input) and checks that a dated `## Adversarial review (YYYY-MM-DD, <sha>)` names each one, at a commit after which nothing high-risk changed, or an `Adversarial review: not needed (<sha>) — <reason>` line. It cannot tell whether the review was real or the reason holds: a section that names a risk without saying what was attacked and what came of it, or an opt-out on a real risk (a new `sudo`, a token passed to a child, a deletion), is blocking.

## Recipes and onboarding

DuoUpdater runs only on Apple Silicon Macs with macOS 15 or later (`App/project.yml`). Copies that exist only on an Intel Mac or on an older macOS are not a group of users, and a gap that only shows on those hosts is not a finding.

- **A recorded gap counts only when its reason holds.** Check the audit's stated reason against the vendor's source or releases (a claim like "their own updater already moves them to the latest" must be true at that version). When the repository already has the mechanism for the group (`BundleIDMigration` for old bundle IDs, `OneClickGate` to keep detection but withhold one-click from another edition or major, `.publishedDigestOnly` for ad-hoc builds), the audit must say why it doesn't apply. A group the rule would offer a wrong version or replace with another edition is never a valid gap. Without a reason that holds, treat the group as neither covered nor recorded, whatever its worst case. A group the audit says it didn't check is neither covered nor recorded only if, for a plausible state of those copies, the rule would offer them the wrong version, one-click would replace them with another edition, or they would silently get no detection. A group, unrecorded or unchecked, whose worst case is a refused install (the Team-ID gate refusing a different signer) is not a finding.
