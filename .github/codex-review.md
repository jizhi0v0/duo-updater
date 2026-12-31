# Optional Codex review

Official GitHub Codex reviews are optional and requested manually when useful.
Do not automatically request a review, retry quota failures, or require a clean
cloud receipt before merging. The cloud PR task is paused; the review gate and
cloud wakeup workflows have been removed.

The required checks are `test`, `real-machine`, `adversarial-review` and
[`acceptance-coverage`](../scripts/acceptance.md). The local coverage review is
independent of the optional GitHub Codex review.
Use current-head evidence and resolve confirmed P0/P1 findings before merging; an
optional review does not replace CI, real-machine validation or local review.
See [REVIEW.md](../REVIEW.md) for review criteria.

Pure owner-authored nightly scan-state changes retain their narrowly scoped
lightweight data-validation path in `scripts/check_nightly_data.py`.
