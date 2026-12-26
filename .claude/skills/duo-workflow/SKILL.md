---
name: duo-workflow
description: Investigate Duo Updater revision mismatches, stale documentation links, CI time savings, recurring endpoint alerts or cancellation evidence. Replay the six local workflow evaluations when comparing agent changes.
---

# Investigating Duo Updater

Use the parts relevant to the task.

- **Revision or stale link.** Pin the requested commit. Keep the index and local edits intact. Check both the target and its references at that commit with `git ls-tree` and `git grep`. Count matching files and occurrences separately. A reference cannot establish the missing text.
- **Swift overloads.** Try `python3 scripts/swift_context.py --rev HEAD App/Sources/AppListModel.swift openToolbox openTestFlight` for scattered definitions. Omit `--rev` for working files. The 8 KiB default covers complete bodies or returns a diagnostic. Expand for attributes, conditional branches, call sites, cleanup and assertions. Read simple ranges directly.
- **CI time.** Recompute completion of the longest dependent path before and after. Parallel jobs can absorb part or all of a step's savings. Keep measured time separate from projections.
- **Alerts.** Batch investigation by host. Preserve app, channel, issue and recovery history. A new failure after recovery is a recurrence. Recheck live status before taking any authorized action.
- **Cancellation.** Establish that work parked or started before cancelling it. Check the next request, stale writes and permits. A passing count alone can hide a missing observation.

To compare workflow changes, follow the [local evaluation procedure](../../../bench/workflows/README.md#local-evaluations). Keep the scoring key outside the task directory.
