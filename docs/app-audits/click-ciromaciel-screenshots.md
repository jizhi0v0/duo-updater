# Screenshots

## Update detection

The [direct release](https://github.com/ciro-maciel/screenshots/releases) uses `click.ciromaciel.screenshots`. Select only the versioned DMG with the lowercase `macos` suffix.

The rule matches stable releases. Homebrew-managed copies and apps with a Mac App Store receipt keep their usual update sources.

## 历史与实测

The earliest sample was 0.2.0 (build 0.2.0). The previous release 0.3.5 (build 0.3.5) and current release 0.3.6 (build 0.3.6) share the bundle ID and Team ID `4X58N3TK8V`. Neither declares `SUFeedURL`. The current executable supports `arm64` and requires macOS 14.0 or later.

Before this change, Duo returned `unknown` for 0.3.5.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected GitHub. With the app closed, the signed Release CLI upgraded 0.3.5 to 0.3.6 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 0.3.5 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

Duo uses the [GitHub release asset](https://github.com/ciro-maciel/screenshots/releases/download/v0.3.6/Screenshots-0.3.6-macos.dmg) and verifies the code signature and matching Team ID. I checked notarization separately with Gatekeeper in the VM.

Duo downloaded the full 1,471,163-byte archive in both the closed and running trials. That size matched the independent archive check. The channel verifier reported no delta. This run did not test reuse of downloads staged by the app.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the current GitHub release, with 4 items for 0.3.6. The pane showed no separate headings for this release.

```text
changelog pane  source structured: 1 entries; newest 0.3.6: 4 items, headings []; first items ["Install with one line: `curl -fsSL https", "Or download the .dmg and drag Screenshot", "Coming from 0.1.x: this build is signed "]
```

## Nightly monitoring

The stable release check is `github:ciro-maciel/screenshots:stable` and the archive check is `install:github:ciro-maciel/screenshots:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
