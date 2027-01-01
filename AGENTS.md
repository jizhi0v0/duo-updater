# Repository guidance

## Release notes

For stable and beta release preparation, follow the [CHANGELOG.md writing guide](CHANGELOG.md).
Start from what people can now do or what problem they will stop seeing. Combine
related commits into one user-facing change, then translate the curated entries
with the same categories and bullets. The publish script supplies the release date.

## Implementation

Define the observable result and the existing behavior to preserve. Choose
[checks](REVIEW.md) that address the risks of this change. If a check fails,
try another approach. Ask before changing the acceptance criteria and report
any verification that still needs a real machine.

To read overloads or a group of scattered definitions in a large Swift file, use
`python3 scripts/swift_context.py [--rev REF] FILE.swift NAME [NAME ...]`.
Use a direct read for simple lookups. Expand for ambiguous results, attributes,
callers, state changes and tests.

See the [workflow guide](bench/workflows/) for examples and optional model choices.
Use [duo-workflow](.agents/skills/duo-workflow/SKILL.md) for workflow evaluations.

## Code Review Rules

- Pure stable release preparation needs no independent code review or Mac
  and VM acceptance. The base verifier must confirm that only the app and
  helper version/build pairs increase together and that one matching entry
  is inserted in every source changelog. Preserve prior text and matching
  category and bullet counts. Any other change follows normal review.
  Keep full CI, signing, notarization and update feed verification.
- Nightly scan state needs no code review: only owner-authored, same-repository
  `verify/baseline-<YYYYMMDDTHHMMSSZ>` PRs modifying `verify/baseline.json`, or
  `verify/install-<YYYYMMDDTHHMMSSZ>` PRs modifying `verify/identities.json`
  and/or `verify/install-baseline.json`. Any other changed file, deletion or
  rename follows the normal review rules, even on those branches.
- Read [REVIEW.md](REVIEW.md) before reviewing. It contains the repository's
  blocking criteria and checks learned from previous defects.
- Review the pull request's own diff against its merge base. Read surrounding
  code as needed, but report only defects introduced or exposed by the change.
  The PR description and comments explain intent; verify their claims.
- Apply [review severity](REVIEW.md#what-is-blocking) in both independent
  reviews. Only confirmed P0/P1 findings block. Keep P2/P3 advisory and
  out of repair loops and owner escalations. Missing required checks or
  incomplete reviews still prevent merge.
- Report concrete wrong behavior or actionable false claims. Do not report
  style, naming, formatting, optional refactors, missing tests alone, or
  pre-existing problems. For each finding, name the triggering input or state
  and cite the changed lines. Before posting, search for guards, callers and
  tests that could already prevent it; drop findings you cannot confirm.
- When revisiting a PR, read previous findings and the author's responses.
  Check whether fixes work and introduce new defects. Do not repeat a finding
  rejected with evidence unless the changes provide new evidence.
- For recipe or app-audit changes, first enumerate the installed-copy groups
  from the audit, `CHANNEL_COVERAGE_TODO.md` and repository context: old bundle
  IDs, editions, release tracks, version ranges and signing differences. Then
  check coverage or justified gaps using the criteria in REVIEW.md. Supported
  hosts are Apple Silicon Macs running macOS 15 or later.
- Check external claims against vendor sources when available. If an endpoint,
  signature, third-party default or OS behavior cannot be verified, identify it
  as unverified rather than calling it wrong. Distinguish claims the behavior
  depends on from incidental claims; uncertainty alone is not a defect.
- Run checks only when the required tools are available. A Linux review
  environment cannot validate the macOS app, installer or real-machine behavior;
  assess the PR's recorded evidence and state any validation limits accurately.

Official GitHub Codex review is optional; see [the policy](.github/codex-review.md).
CI and the real-machine and local adversarial-review records remain required.

## Review limits

- Count acceptance scope reviews and code reviews together for one change.
  Round 1 reviews the full diff against the PR intent. Round 2 verifies
  fixes, regressions and missing required evidence without widening scope.
  Round 3 checks only unresolved blockers and regressions from the latest
  fix.
- Stop automatic iteration after round 3 (`scripts/acceptance.py` caps
  completed scope rounds per PR on this machine as well as failed attempts
  on one head). Track code review and preflight rounds alongside them.
  For a rebase, check [scope revalidation](scripts/acceptance.md#scope-revalidation)
  before spending another full review. Follow the bounded repair and
  unchanged-sync exceptions in the local pilot when eligible. Inspect the baseline changes and
  retain all current-head requirements. For CI-only drift check
  [equivalent machine inputs](scripts/acceptance.md#equivalent-machine-inputs)
  before queuing for machines. Leave remaining gaps or disputed findings for the
  repository owner to decide; see [REVIEW.md](REVIEW.md#follow-up-reviews)
  and [scripts/acceptance.md](scripts/acceptance.md). All required checks
  still apply to the latest head.

## PR completion

- Use normal pushes and SHA-bound merges, respecting branch protection. Read
  the current head, checks and unresolved review threads before merging.
  Evidence for an older head never approves a newer one.
- Require `test`, `real-machine`, `adversarial-review` and `acceptance-coverage`
  to pass. Respect drafts, explicit author holds and confirmed unresolved P0/P1 findings.
- Use the [local pilot](scripts/acceptance.md#local-pilot-for-concurrent-prs)
  when supported by the trusted base. Check committed coverage before push,
  coordinate final candidates per target, log code and preflight decisions,
  and record outcomes for the first 20 dual-machine PRs. Pause a stalled
  candidate so independent work can advance. Run eligible repair
  and sync reviews and manage resource handoffs without user input. Only
  when a decision or action genuinely needs the user, use the in-chat
  Question tool. Never ask the user to open a terminal, page through
  packets or type a confirmation.
- Start independent reviews alongside CI before reserving test machines.
  [Stage general suites](scripts/acceptance.md#schedule-a-supervised-run)
  when devices are shared and the trusted base supports it. Build before
  acquiring the screen, release it for background guest work where permitted
  and keep private per-PR progress. Check whether a sync is needed before
  repeating work. Never combine observations from separate attempts.
- Follow [the acceptance procedure](scripts/acceptance.md) for product changes.
  Map every shipped path and add observations for new behavior. Check the
  complete diff and local review packet before running tools on a signing
  machine. Keep local transcripts private.
- During a release, use `gh event listen` on the version-preparation or
  Sparkle appcast PR when its required checks are pending. Subscribe to
  `com.github.pull_request.check_suite.status.changed.v1`. After the listener
  attaches and after each event, read the current PR head SHA and required
  check status. Fall back to polling when the event stream is unavailable.
- Do not automatically request official Codex reviews or wait for a clean
  cloud receipt. Cloud review quota exhaustion does not block merging.
- For the pure nightly scan-state exception above, `test` uses the Linux
  `nightly-data` check instead of Swift/App/Core tests and unsigned builds.
  It validates pinned JSON blobs, schema/types, dates, counters, URL digests
  and preservation of existing installer identity/provenance. The verified
  merged-state push uses the same light CI path. Keep evidence checks and
  genuine holds; changes outside scan state follow normal validation.
- When necessary real-machine validation is missing, apply `needs-real-machine`,
  explain the missing evidence and leave the PR open. Do not invent results or
  add an untrue opt-out. Remove the hold only after the required evidence exists.
