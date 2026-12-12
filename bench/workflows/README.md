# Duo Updater coding and review guide

[中文](README.zh-CN.md) · [Repository rules](../../AGENTS.md) · [Review checks](../../REVIEW.md)

## Choosing a workflow

Start with one GPT-6.3 Astra Low agent for a bounded change. Before editing, trace one input to its observable result. Before handoff, inspect the diff and exercise a neighboring case. A short example is enough.

| Change | What to verify |
|---|---|
| Add a source using an existing recipe | Start from an older eligible copy. Check the selected build, asset and notes. Try a second copy on another track. |
| Change a shared parser or record key | Exercise an existing caller and a malformed input. Check that lookup and cleanup agree on which record is affected. |
| Change a menu action | Refresh and reorder the list while the menu is open. The action must still target the original copy or become unavailable. |
| Change installation or recovery | Simulate a successful exit with unchanged files. Compare the attempted build, installed build and history. Test cancellation on each side of the commit point. |

**When to increase effort.** If callers disagree or a failure is hard to reproduce, use Medium to trace both paths and isolate a failing example. Resolve unclear product behavior with the maintainer. File count alone does not justify escalation. Delegate only when authorized, with separate work and one owner for integration.

**Independent review.** Use a fresh Medium session for routine code changes. Go straight to High for privileged helpers, signature or ownership decisions, destructive cleanup, install commits and rollback, or shared asynchronous state that can redirect a write. Give the reviewer the requirement and diff. Ask for the triggering input, execution path and consequence. Verify the finding, then retest the fix and the original success case.

These are practical defaults informed by [cross-project results](https://github.com/jizhi0v0/gpt-coding-benchmarks/blob/main/gpt-6.3/README.md). The Duo experiments did not establish a winning reviewer tier. A model choice alone cannot satisfy the [local adversarial review](../../scripts/check_adversarial_review.py) or [real-machine evidence](../../.github/workflows/real-machine.yml) rules. Follow the repository's PR requirements and exceptions.

## What the 46 runs showed

| Experiment | Design | Observed outcome |
|---|---|---|
| Model and workflow | Five configurations on three tasks, two configurations on three extra tasks, one Persistent run | 22/22 passed common tests, 19/22 passed blind judgment, 18/22 passed the original expanded decision (11/15 core, 6/6 extra, 1/1 Persistent) |
| Delegation and review | Six workflows across three tasks, one run per cell | Frozen automated checks rose from 17/18 to 18/18. Blind judgment accepted five final outputs. Strict adjudication accepted three, or four with the disputed rounding case relaxed |
| Timing of contract checks | Three paired tasks with the same model and continuous context per run | Both orders passed automated checks 3/3. Follow-up probes found the same boundary failure in both versions of one task |

Only one first-round run actually delegated. The GPT-6.2 Astra Low lead used two Sol workers with overlapping activity and was the only configuration to pass the differentiating task after extra checks. The delegation instructions and execution settings varied. This does not isolate a model effect. The second round distinguished permission from required delegation. Optional delegation did not reliably produce collaboration.

A later audit identified a missed boundary case in five of six final solutions on one second-round task. None of the five relevant reviews flagged it. A separate review-driven change introduced an accounting error. Preserve original scores alongside later findings. Exercise sibling inputs, verify read-only behavior and check persisted results. The third round gives no reliable reason to require formal contract checks before implementation.

Counts refer to runs on a small set of repeated tasks. The acceptance rules differ across rounds. No pooled win rate or subscription-efficiency estimate follows. Only methods and aggregate outcomes are published.
