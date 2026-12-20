# Duo Updater coding and review guide

[中文](README.zh-CN.md) · [Repository rules](../../AGENTS.md) · [Review checks](../../REVIEW.md)

## Choosing a workflow

For a bounded change, start with one GPT-6.3 Astra Low agent to implement and test it. Define the expected result and what must keep working. Pick examples below that match the risks of the change.

| Change | What to verify |
|---|---|
| Add a source using an existing recipe | Start from an older eligible copy. Check the selected build, asset and notes. Try a second copy on another track. |
| Change a shared parser or record key | Exercise an existing caller and a malformed input. Check that lookup and cleanup agree on which record is affected. |
| Change a menu action | Refresh and reorder the list while the menu is open. The action must still target the original copy or become unavailable. |
| Change installation or recovery | Simulate a successful exit with unchanged files. Compare the attempted build, installed build and history. Test cancellation on each side of the commit point. |

**App onboarding.** Start with Low for established GitHub Releases, Sparkle or Electron paths. Follow the [app audit guide](../../.agents/skills/app-audit/SKILL.md) to check generic coverage before adding a rule. In a batch, verify each app’s channels and old and new versions. Consider Medium to investigate an unclear custom protocol or ambiguous version fields. Use High for independent review of shared update engine changes, new install mechanisms or signature checks. Duo has yet to compare GPT-6.3 effort levels systematically on onboarding.

**When to increase effort.** If callers disagree or a failure is hard to reproduce, use Medium to trace both paths and isolate a failing example. Resolve unclear product behavior with the maintainer. File count alone does not justify escalation. Delegate only when authorized, with separate work and one owner for integration.

**Independent review.** Use a fresh Medium session for routine code changes. Go straight to High for privileged helpers, signature or ownership decisions, destructive cleanup, install commits and rollback, or shared asynchronous state that can redirect a write. Give the reviewer the requirement and diff. Ask for the triggering input, execution path and consequence. Verify the finding, then retest the fix and the original success case. `scripts/acceptance.py review` applies the same risk-based default (`medium` for routine suites, `high` for policy and high-risk paths), separates blocking `gaps` from non-blocking `notes`, narrows follow-up rounds to prior gaps, and caps automatic loops at 3 rounds.

These are practical defaults informed by [cross-project results](https://github.com/jizhi0v0/gpt-coding-benchmarks/blob/main/gpt-6.3/README.md). The Duo experiments did not establish a winning reviewer tier. A model choice alone cannot satisfy the [local adversarial review](../../scripts/check_adversarial_review.py) or [real-machine evidence](../../.github/workflows/real-machine.yml) rules. Follow the repository's PR requirements and exceptions.

## Official guidance and local choices

OpenAI’s [GPT-6.3 prompting guide](https://developers.openai.com/api/docs/guides/latest-model?model=gpt-6.3-astra#prompting-best-practices) recommends starting with the existing prompt, removing broad constraints one at a time and keeping conventions the project relies on. Compare results on the same tasks at the usual reasoning effort. [Codex best practices](https://learn.chatgpt.com/guides/best-practices) favor concise repository instructions grounded in recurring problems.

Duo chooses effort levels by risk. When verification fails, try a different approach and ask before relaxing the acceptance criteria. For example, a successful download establishes only that the package arrived. If installation cannot be verified, identify the missing evidence and complete the remaining checks.

For difficult investigations requiring sustained experimentation, consider evaluating [persistent reasoning](https://developers.openai.com/api/docs/guides/persistent-reasoning) separately. Duo has only one such run, too little evidence to make it the default.

## What the 46 runs showed

| Experiment | Design | Observed outcome |
|---|---|---|
| Model and workflow | Five configurations on three tasks, two configurations on three extra tasks, one Persistent run | 22/22 passed common tests, 19/22 passed blind judgment, 18/22 passed the original expanded decision (11/15 core, 6/6 extra, 1/1 Persistent) |
| Delegation and review | Six workflows across three tasks, one run per cell | Frozen automated checks rose from 17/18 to 18/18. Blind judgment accepted five final outputs. Strict adjudication accepted three, or four with the disputed rounding case relaxed |
| Timing of contract checks | Three paired tasks with the same model and continuous context per run | Both orders passed automated checks 3/3. Follow-up probes found the same boundary failure in both versions of one task |

Only one first-round run actually delegated. The GPT-6.2 Astra Low lead used two Sol workers with overlapping activity and was the only configuration to pass the differentiating task after extra checks. The delegation instructions and execution settings varied. This does not isolate a model effect. The second round distinguished permission from required delegation. Optional delegation did not reliably produce collaboration.

A later audit identified a missed boundary case in five of six final solutions on one second-round task. None of the five relevant reviews flagged it. A separate review-driven change introduced an accounting error. Preserve original scores alongside later findings. Exercise sibling inputs, verify read-only behavior and check persisted results. The third round gives no reliable reason to require formal contract checks before implementation.

Counts refer to runs on a small set of repeated tasks. The acceptance rules differ across rounds. No pooled win rate or subscription-efficiency estimate follows. Only methods and aggregate outcomes are published.
