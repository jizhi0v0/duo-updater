# AdGuard native Installer verification, 2026-12-10

Apple Silicon VM, macOS 27.2 (26B123). Workbench used Developer ID Release from `4800a72ff30333e2da1f019fc323b69055093d32`, Team ID `RS59HDH7Y3`, executable SHA-256 `baa930e6664fe9d2fb081cecc2b6e101258ce8a0240c977949aafeaeb6b8e046`. `AutoRestartAfterUpdate` was at its default, enabled. Timestamps below are UTC, normalized from VM process sampling and `/var/log/install.log`. [Collected process and PackageKit excerpts](process-timeline.log) retain their original time zones.

| Round | Time | Observation |
| --- | --- | --- |
| Closed | 12:35:39 | AdGuard main process absent. App 2.20.4 (2641), inode 450615, Helper 28148. |
| Closed | 12:36:06 | Workbench Update opened macOS Installer. Standard Install asked for macOS authorization. |
| Closed | 12:36:30–32 | `preinstall` logged Helper bootout. Process sampling saw 28148 disappear, on-disk build 2645 and new Helper 37488 in that order. PackageKit wrote receipt 2645. |
| Closed | 12:36:41 | AdGuard 2.20.5 (2645), inode 462357, Team `TC3Q7MAJXF`, strict deep signature and Gatekeeper accepted. Main process stayed closed. Workbench reported up to date. |
| Running | 12:37:57 | Reinstalled 2641 without launching 2645 first, then launched old app PID 39186, Helper 38938 and an active 2641 extension. Vendor reported 2.20.5 available. The new-file scan found no AdGuard/Sparkle archive over 8 MiB in the accessible user cache, Application Support and Containers directories. |
| Running | 12:38:44 | Workbench Update opened macOS Installer while 39186 and 38938 remained alive. Installer requested Close Application and Install. |
| Running | 12:39:13 | Escape dismissed the focused Installer quit confirmation. Receipt 2641, inode 465167 and both processes were unchanged. No package scripts started. |
| Running | 12:39:19 | On confirmation, PID 39186 received Quit AppleEvent and exited. The Installer sheet remained present after the app exited. Dismissed the sheet and clicked Install again on the same package. |
| Running | 12:40:02–05 | `preinstall` logged Helper bootout after the old app had exited. Process sampling saw 38938 disappear at 12:40:02, build 2645 at 12:40:03 and new Helper 42567 at 12:40:04. Receipt 2645 was written at 12:40:05. |
| Running | 12:40:11 | No automatic relaunch or Workbench Relaunch action was observed after the Installer quit. Manually opened the updated app after verifying inode 470874, Team, strict deep signature and Gatekeeper. |
| Running | 12:40:33–34 | New app PID 42821 connected to the privileged vendor helper and logged `ANServiceManager: Start: +++Started VPN service`. Network extension 2.20.5/2645 was activated and enabled. Workbench reported up to date. |
| Running | 12:40:57–12:41:07 | The on-disk build remained 2645 over ten one-second reads with PID 42821 still running. The older extension was terminated and marked by macOS for removal on reboot. |

The package's own `must-close` request blocked mutation while the main app was running. The running path tested an unstaged vendor update. The only update staged for retry was the one downloaded by DuoUpdater. An app-owned downloaded package and a contention fixture were not observed.

Live CLI was a Developer ID Release built from Swift source digest `0831c578903d1c417f6c2a1dc3a9f5b188337be4fc20c4cd5a62007c4902369c`. `duo verify --only com.adguard.mac.adguard --no-installed` passed the changelog check. `duo verify-install --full --only com.adguard.mac.adguard` verified all six catalog entries with Team `TC3Q7MAJXF`, zero warnings, unresolved entries or skips. `channel-verify` on nine extracted signed vendor bundles confirmed track and Sparkle source on each. `make test` passed all three parts.

The signed CLI trapped under VMPal's guest execution context on the experimental baseline and final source. Running the same candidate from Terminal in a guest scratch directory passed. `duo check com.adguard.mac.adguard --all --json` returned `installedBuild: 2645`, `latestBuild: 2645`, `source: Sparkle`, and `status: up-to-date`. `duo backups list --json` listed the retained 2.20.4 rollback point at 12:38:29, and the 2641 backup bundle passed strict deep signature verification.

## Guest cleanup

AdGuard's per-install test CA was temporarily trusted with authorization and the app was closed after validation. The exact guest test certificate and system trust entry were removed. Readback at 12:45:16 matched the pre-test system and user trust dumps and both AdGuard certificate inventories. Proxy settings matched preflight. Restored the guest’s prior DuoUpdater 0.5.42 and Dock setting. AdGuard 2645 and its Helper remain installed. The app is closed and the 2641 backup remains available.
