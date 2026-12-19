# Nested app path acceptance

Run the same signed Release executable on an Apple Silicon Mac and its macOS
test VM. The runner builds it from the exported checkout using
`/bin/bash scripts/acceptance/nested-app-paths/build.sh "$out"` and invokes
`"$out/Acceptance"` without arguments. A successful run requires exit status
zero and every case in `TEST_MAPPING`. The process creating a temporary bundle
must remove it on success and failure.

## What should fail before the fix

On main at `50f9d2713`, the first check should fail when the kernel reports
`/private/tmp/…` for the live worker and Foundation returns `/tmp/…` for its
bundle. The worker is independent, so the refusal must identify its PID and
offer the Relaunch wording. A setup failure, a missing worker or a different
activation policy does not demonstrate this bug.

The driver installs nothing. It checks that every child inherits the
supervised process group and waits for each one to exit. It copies itself into new temporary bundle
layouts, including a separate sibling, and starts only those copies. A child
reports its own executable path, parent PID, PID, activation policy and the
arguments already available to it as a nested executable. A pipe keeps it
alive until the parent has checked the decision. The parent verifies its PID
against the one it launched. There is no whole-machine process scan.

- The same worker can be an independent app or the instance of an agent
  declared through a symlink. A service's child must still block. A child
  started by the ordinary main application must pass.
- `NestedAppGuard.refusal`, `check` and `InstallCoordinator.processRefusal`
  must agree on the target. Verify both user-facing messages and which
  installation routes use the check.
- A sibling must block its own bundle only. The saved launch path
  is supplied after unlinking a still-running test executable. Reverse
  aliases for tmp, var and etc, VM versus relay arguments, regular apps,
  login items, framework helpers and a host-replaced launcher use synthetic
  process records. They do not require changing system paths or running
  vendor software.
- For the existing DeskPort preflight rule, use another signed copy of
  the probe. Only that copy should require quitting for a GitHub update
  across 0.4.5. Check a saved launch path, both directions of a sibling comparison,
  both sides of the threshold and a different source. With each respective
  signed copy still running, remove its bundle and supply the saved path
  using each spelling. A sibling must still be allowed to update.
- Keep direct and relative links to a removed app and its removed parent,
  including a literal dot in the removed part of the destination.
  Both refusal paths must still identify the saved worker and ignore the
  sibling, cyclic link and broken traversal. Check a missing top-level path with
  synthetic paths only. Check component boundaries with Unicode marks on
  either side, including an XPC ancestor and a tool below the main directory.
  Compare a host-replaced launcher with a helper that exits with the host,
  each with and without the host present. Repeat at a marked name below
  the login items and frameworks directories, lookalike directories, and
  a machine helper with valid and invalid relay arguments.
- While the signed worker stays alive, rewrite the declaration through a
  missing component, a dangling symlink and an ordinary file followed by
  `..`. Each invalid declaration must leave the worker blocked. Restore a
  direct path and a valid symlink in turn, then remove each declaration to
  show that the same worker is checked afresh. Read the public declaration
  list directly for linked roots and invalid paths, including an embedded
  NUL in a binary plist. A working symlink into a same-prefix sibling,
  a relative path to that executable, its absolute path and a leading
  slash before the local relative path must all leave the public list
  empty and the local worker blocked.
  With two live workers, a valid directory link
  followed by `..` must exempt only the physical target.
- With synthetic parent and child records and known arguments, check that a
  service cannot hide its child after a link disappears. The same executable
  with different arguments must still count as an ordinary parent.
  Check both the public declaration reader followed by the blocker check
  and the full refusal path, before and after removing the link target.
- With a direct service declaration, keep two workers alive while removing
  only the executable. Supply their saved launch paths and original arguments.
  Only the matching service may pass. A different invocation, unreadable
  arguments and the service's independent child must still block. Invalid
  intermediate components must not grant this exemption. A stale live
  snapshot, a directory at the former file path, a dangling final link
  or a missing parent is insufficient. A leading dot or a working link
  to the same parent directory must preserve the original decision.
- Compare each of `Applications`, `tmp2`, `various` and `etcetera` in both
  directions with and without the `/private` prefix. Only the worker's own
  bundle may claim it.
- Repeat the alias check with a bundle name starting with a combining mark.
  For a file name starting with the same mark, distinguish a missing leaf
  from a missing parent. Check the public declaration collection, service
  match and sibling process when the first directory inside the bundle
  starts with a combining mark.
- Resolve a linked installation directory before and after removing a
  bundle with two running copies of the probe. Keep both the saved DeskPort
  and nested app checks tied to that bundle. Check the unmodified public
  process fields, and ensure unlinked services cannot be enumerated as
  resolved declarations.

The declaration reader returns a `LaunchAgents` collection. Iteration lists
only the programs resolved inside the bundle. Pass the collection directly
to `blockers` to keep evidence about a removed service executable or link.
The array overload remains available for explicit, known declarations.

## Timing checks

Within the Core package the focused `NestedAppGuardTests` use both Foundation
and kernel path spellings. They supply process records before download, after
download, inside apply before exchange, after waiting for the apply permit and
after fetch. The exchange uses temporary files. The brew command is a stand-in:
it must not run after a refusal at the permit, and it must fetch but never
install after a refusal at the fetch. These are separate tests of the internal
coordinator, outside the public Release driver.

## Coverage still needed

The check covers shared guard decisions. It cannot certify the popover,
command output, backup and quit sequencing, a refused quit, the final
exchange check, or a Homebrew install. For #1781, verify staged Relaunch in
the app and CLI, the refusal before copying or quitting, and the stale note
clearing on retry. Plain restart has no staged swap. Keep the checks before
download (#1004), after waiting for the permit and just before exchange
(#1743), and after fetch but before installation (#1744). Preserve the
no-retry rule for a refused delta.

## Process ownership remains open

The comparison fix keeps the direct-parent rule and the existing limits on
argument collection. In particular, the production collector does not supply
arguments or activation policy for a top-level executable. The same parent
path, unknown arguments and child can describe an ordinary host or a service,
with opposite desired outcomes. Neither the declaration alone nor a fixture
label proves which process will survive. The known-argument service check
above does not settle this distinction, a service's grandchildren or which
executable represents a running host.

An unresolved declaration can also be a once-valid path whose intermediate
directory or link disappeared. It cannot exempt the executable. If the path
and arguments still match, its child remains blocked under the existing
parent rule. The same fields can describe an ordinary parent whose declaration
was always invalid. This ownership question remains open in #2621.
