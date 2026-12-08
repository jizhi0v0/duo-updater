# Apple Silicon VM verification SOP

Use this procedure for Phase 4 end-to-end verification and PR `Real-machine
result` evidence. Prefer an isolated **Apple Silicon macOS VM** (e.g. VMPal)
over modifying the host's `/Applications`.

## Pre-flight checks

1. **Build from the final head commit.**
   - Run `make cli` (or build the Developer ID-signed Release CLI / harness)
     from the **exact commit** being shipped. Record the commit SHA or source
     digest in the PR description.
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

Installing an older release of the audited app in the VM (or disposable test
path), launching it, running `duo install` / `duo restart`, and quitting it are
pre-authorized. Still ask before entering credentials, licences, or deleting
unrelated user data.

### Round 1 — Closed-app in-place upgrade

1. Confirm no unintended production copy is overwritten
   (`mdfind "kMDItemCFBundleIdentifier == '<bundleID>'"`).
2. Copy the previous official release into `/Applications/<App>.app` (`ditto`
   from mounted read-only DMG or extracted ZIP — do not launch it).
3. Run `duo check <bundleID>` (by bundle ID, since display names can differ)
   and confirm the expected source and target version.
4. Run `duo install <bundleID> --yes --json`. Record `outcome`, duration,
   `CFBundleShortVersionString` & `CFBundleVersion` before/after, inode change,
   `codesign --verify --deep --strict`, `spctl -a -vv -t exec`, Team ID, and
   `duo backups`.
5. Re-run `duo check <bundleID>` (or `channel-verify`) and confirm the updated
   copy now reports **up to date**.
6. Run `channel-verify <previous package> --expect <channel>` and record the
   verbatim `changelog pane` line.

### Round 2 — Running app, restart tracking & self-updater stash

Run this round whenever the app has a self-updater, background helpers, or
**identical `CFBundleVersion` across releases** (e.g. Feishu, PixPin):

1. Reinstall the previous release, record `T0=$(date +%s)`, and launch it.
2. Let its own updater check/stage if applicable, then diff new large files to
   fill column 2 of the **已停放整包** table:
   ```bash
   find ~/Library/Caches ~/Library/"Application Support" ~/Library/Containers \
     -type f -size +8M -newermt "@$T0" 2>/dev/null
   ls -la "<dir of each hit>"
   ```
   Ignore databases/logs. Note the path, size vs vendor package, completion
   record file/fields, and version inside the archive. If the updater applies
   immediately on relaunch, check the app's own log before writing 无.
3. If `SelfUpdaterStash` supports that layout and the staged version matches
   the target release, confirm `duo install` logs `local stash hit`
   (`bytesDownloaded: 0`).
4. Run `duo install <bundleID> --yes` while the app is running, then test
   `duo restart <bundleID>` (or Workbench manual/auto relaunch). Poll the
   on-disk version for ~10 s afterward to verify:
   - The old process exits and the new process runs the updated version
     (especially critical when `CFBundleVersion` did not change);
   - The app's own updater did not revert the bundle (to test collision, stage
     an *older* build than duo installs when a test hook is available).

## Live nightly & cleanup checks

- Run live verification on the **same final head build**:
  - `duo verify --only <bundleID>` (pass `--github-token-env GH_TOKEN` for
    GitHub-backed apps per `nightly-coverage.md`)
  - `duo verify-install --full --only <bundleID>` (confirm zero warnings/skips
    and valid bundle/Team/arch identity)
- Clean up test installs reversibly (on host, move to Trash via Finder
  `osascript`, never `rm`; in a VM, leave state clean and report what remains,
  including `duo backups` and any temporary settings).
