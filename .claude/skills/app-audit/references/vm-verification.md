# Apple Silicon VM verification SOP

Use this procedure for Phase 4 end-to-end verification and PR `Real-machine
result` evidence. Prefer an isolated **Apple Silicon macOS VM** (e.g. VMPal)
over modifying the host's `/Applications`.

## Pre-flight checks

1. **Build from the final head commit.**
   - Build from the **exact commit** being shipped. For CLI verification, use
     `make cli` or an equivalent Developer ID-signed Release CLI at the path
     granted App Management. For Workbench, use the signed Release app and
     matching helper. Record the commit SHA or source digest in the PR.
   - If you fix code after review, **re-build and re-verify** the affected apps
     on the new head — evidence from an older head does not cover a newer one.
2. **Verify VM network & proxy health first.**
   - A dead local proxy (e.g. `127.0.0.1:9090` refusing connections) causes
     false Gatekeeper notarization failures (`Unnotarized Developer ID`),
     TLS handshake errors, and DNS failures.
   - Confirm direct/working connectivity before diagnosing vendor endpoints or
     Gatekeeper tickets. If you apply any temporary DNS/proxy override for a
     CDN hostname, **restore VM network settings immediately after** and record
     both the temporary override and restoration.
3. **Validate historical packages before installing.**
   - Prefer official vendor archives. If an older release must come from a
     third-party archive, verify `codesign --verify --deep --strict`, exact
     Team ID match against the current official package, and Gatekeeper
     notarization (`spctl -a -vv -t exec`) **before** installing it.
4. **Clean app data before downgrade or cross-major tests.**
   - Replacing a newer major that has already launched/logged in with an older
     major (e.g. 5.x → 4.x) can crash the older binary (`EXC_BAD_ACCESS` on
     incompatible local databases). Remove the app's own data directories first
     when setting up an older-version fixture.

## Two-round end-to-end verification

Run both rounds for a newly enabled or materially changed one-click install
route. This applies to the app and install route in the current change.
Installing the older release in an isolated VM, launching it, testing the
update and quitting it are part of the audit. A disposable host path only
isolates bundle replacement. Use a VM for packages that modify host-wide
services or extensions, unless the user authorized those changes on the host.
Ask before entering credentials, licences, or deleting unrelated user data.

### Round 1 — Closed-app in-place upgrade

1. Confirm no unintended production copy is overwritten
   (`mdfind "kMDItemCFBundleIdentifier == '<bundleID>'"`).
2. Install the previous official release in the VM and leave it closed. Use
   its official installer when the old release needs services or registration;
   copying the bundle alone does not recreate that installed state.
3. Run `duo check <bundleID>` (by bundle ID, since display names can differ)
   and confirm the expected source and target version.
4. Run the changed install route. For the Workbench preference cases below,
   click **Update** in Workbench, including with the app initially closed.
   Use `duo install <bundleID> --yes --json` for installer-only verification
   when the CLI exercises the same route. Record outcome, duration,
   `CFBundleShortVersionString` & `CFBundleVersion` before/after, inode change,
   `codesign --verify --deep --strict`, `spctl -a -vv -t exec`, Team ID, and
   `duo backups`.
5. Re-run `duo check <bundleID>` (or `channel-verify`) and confirm the updated
   copy now reports **up to date**.
6. Run `channel-verify <previous package> --expect <channel>` and record the
   verbatim `changelog pane` line.

### Round 2 — Running app, restart tracking & self-updater stash

1. Reinstall the previous release and launch it.
   Confirm it is operational. Record the old PID, build and any active
   service the package replaces immediately before starting the update.
2. Use a running fixture with no staged vendor update for the install round.
   When necessary, use the app's supported preference to pause automatic
   downloads, then restore it after the run. For a route offered in Workbench,
   click **Update** there. Check the relaunch preference against the expected
   behavior below before clicking **Relaunch** or starting the app yourself.
   For a CLI-only route, use its install and restart commands. Observe prompts,
   errors and exit/relaunch behavior through the first healthy launch.
3. If the route permits updating a running app, confirm the old process exited
   and the new PID runs the updated build. Verify the affected function or
   connection to the updated service. For a route intentionally gated on manual
   quit, verify the expected refusal and unchanged app/process state, then
   quit and finish the upgrade through the same entry point.

#### Workbench Update and the automatic relaunch preference

For a new or changed Workbench install path, test **Relaunch updated apps
automatically** with a running app both enabled and disabled. Test the
closed-app round with it enabled, also through Workbench **Update**. Use the
actual download and install path, including an external installer when that
is what Workbench opens. Observe the result before any manual launch.

| At Update click | Outcome | Expected action by DuoUpdater |
| --- | --- | --- |
| App running, preference enabled | Route completes the update and leaves the app closed | Open the verified updated app once. |
| App running, preference enabled | Update completes with the old process still running | Request a normal quit and relaunch. If blocked, preserve the available Relaunch action. |
| App running, preference disabled, or app already closed | Install succeeds | Leave reopening to the user or the vendor installer. |
| Any state | Install cancelled or failed | Skip the post-success relaunch. Recovery after a quit already requested by DuoUpdater follows the route's failure handling. |
| Any state | Vendor has already started the updated app | Leave that process running without sending another launch or quit request. |

For a route that deliberately requires a separate user quit before the
update, verify the guard and treat the subsequent Update click as a
closed-app start. Check explicit **Relaunch** actions and App Store quit
recovery against their own promises. The App Store recovery can restore an
app closed during its update independently of this preference. A vendor
installer may open the app on its own even when the preference is disabled
or the app started closed. Use updater and installer logs and the app's
build and PID transitions to identify the launcher. Report unknown when the
available evidence cannot establish it.

Record the preference, initial app state, install result, observed launcher
and pass/fail. If the app was running and the preference was enabled, verify
the updated app is running after success without a manual open. An app left
closed fails that case. A blocked normal quit after install passes if
DuoUpdater tried to quit the old process and still offers **Relaunch**.
Keep `needs-real-machine` when a required case fails or cannot be verified.
Record any intentional exception with user approval and explain its
effect in the user-facing update flow.

#### Vendor self-updater staging

For apps that stage updates, repeat with a separate fixture. Create a timestamp
marker immediately before launching the old release, let its updater check and
download, then inspect the files created or changed since the marker to fill
column 2 of the **已停放整包** table:

```bash
stash_marker=$(mktemp)
# Launch the old release and let the update download finish.
find "$HOME/Library/Caches" "$HOME/Library/Application Support" "$HOME/Library/Containers" \
  -type f -size +8M -newer "$stash_marker"
rm -f "$stash_marker"
```

Check scan errors before recording that no archive was found. Ignore databases and logs. Record the staged archive's path and size, the
completion record and its fields, and the version inside the archive. If it
is consumed immediately, check the app's own log for a completed download.

Verify the behavior the product offers when an update is staged. It may hand
off to the vendor updater with **Relaunch**, or consume the staged package
through **Update**. If the route consumes a supported stash, verify the
`local stash hit` and zero download bytes from that action. To test contention,
stage a build older than DuoUpdater's target when the vendor exposes a usable
test hook, and poll the on-disk version for ~10 s after relaunch. A staged
**Relaunch** run cannot substitute for the unstaged **Update** run.

#### Packages that stop or replace a background service

Record timestamped events for old PID exit, package execution, service stop
and restart, and healthy new PID. When the package requires the app to exit
first, confirm that the old process is gone before the installer stops the
service or replaces files. Exercise a refused or cancelled quit. If DuoUpdater
requests the quit, installation must not start. If the package requests the
quit, verify that refusal aborts before service shutdown or payload changes.
An installer success receipt and a valid on-disk signature prove the package
landed.

AdGuard is an example. Its PKG stops the live Helper during `preinstall`. A
running old AdGuard may lose its connection and show a Reset prompt before
the package has finished, even if the final version and signature are correct.

#### Record the evidence

Put one result per round in the app audit and the PR's `Real-machine result`
section. Include entry point, initial running state, from/to build, result,
and a reproducible log or receipt. Describe any inapplicable optional
scenario with its reason. If an applicable required round is missing or
fails, record it as such, apply `needs-real-machine`, and leave the PR open.

## Live nightly & cleanup checks

- Run live verification on the **same final head build**:
  - `duo verify --only <bundleID>` (pass `--github-token-env GH_TOKEN` for
    GitHub-backed apps per `nightly-coverage.md`)
  - `duo verify-install --full --only <bundleID>` (confirm zero warnings/skips
    and valid bundle/Team/arch identity)
- Clean up test installs reversibly (on host, move to Trash via Finder
  `osascript`, never `rm`; in a VM, leave state clean and report what remains,
  including `duo backups` and any temporary settings).
