# Update cancellation

These notes preserve the section numbers used in the source and tests.
The commit point separates work that can be discarded from work that must
finish to leave the installation usable.

## §2.3 D2 — Backup and rollback

Cancelling a backup before commit stops the copy and removes its staging
directory. Cancelling a restore before it enters `InstallCommit` leaves the
live app in place. See `InstallChildProcessTests` for both outcomes.

## §2.5 — Quit during installation

An immediate quit once closed the output pipe while Homebrew was replacing
an app. Its next write killed the child after it had removed the old copy.
`QuitCoordinator` asks `QuitGuard` how to handle a quit so work past its
commit point can finish.

## §5.8 — Outcome

`InstallAttemptOutcome.cancelled(at:)` records the stage reached before
commit. Count it separately from failures and successful updates.
`CancelledInstallOutcomeTests` exercises the stage tracker and batch summary.

## §6 — Waiting for termination

The macOS 27 experiment recorded in `App/Sources/QuitCoordinator.swift`
found that calling `terminate` inside a main dispatch block could block
main-queue completion work throughout AppKit's termination wait. Reissuing
the request from a run-loop block let that work finish. The coordinator
handles quit Apple events separately because cancelling one can abort logout.

## §7 — Command line

For a cancelled app install, `duo install --json` reports `outcome` as
`cancelled`, the stage name without progress, and `applied` as false.
See `InstallCancelledTests` for text and JSON output. For tools, Ctrl-C
can prevent queued commands from starting. For the later managed-command
interruption rules see [the manager design](cli-managers-redesign.md) (D15).
