# Retained tools and evidence

These files have uses outside the current build. Keep them when pruning
unused CI steps or unlinked assets.

- `.github/claude-review/` preserves the prompt and input preparation for replaying historical onboarding reviews.
- `scripts/runner-hooks/job-started.sh` and `scripts/test_runner_hook.py` preserve the pre-job guard for older self-hosted runner configurations.
- `scripts/claude-lag-probe.sh` and `scripts/test_claude_lag_probe.py` measure the delay between release signals when scheduled externally.
- `scripts/measure-runtime.sh` samples a running app over time to distinguish sustained growth from a cache reaching its limit.
- `App/Spike/main.swift` and the `duo-tcc-spike` target in `App/project.yml` allow repeating the standalone permissions experiment across macOS versions.
- `assets/sort-menu-{before,after,hover}.png` preserve the original menu comparison and hover state for visual regression checks.
- `verify/issue-1864/`, `verify/issue-1946/`, `verify/automatic-updates/` and `verify/beta-channel/` preserve historical observations for those changes. Current PRs need their own evidence.
- Both skill roots need `fragile-recipe/` for sibling links. Edit the copies under `.agents/skills/` and `.claude/skills/` together and run `python3 scripts/check_skill_docs.py` to check parity and links.
