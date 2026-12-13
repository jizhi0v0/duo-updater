# MacPad

## Update detection

The [direct release](https://github.com/nks-hub/nks-macpad/releases) uses `com.nkshub.macpad`. Only the arm64 ZIP with a 12-digit hexadecimal suffix qualifies. Ignore its checksum file. All three sampled versions use build 1, so compare the release version. The app added its own updater in 0.2.1 and optional installation on quit in 0.2.2. The closed-app test started without a pending download.

The rule matches stable releases. Homebrew-managed copies and apps with a Mac App Store receipt keep their usual update sources.

## 历史与实测

The earliest sample was 0.2.0 (build 1). The previous release 0.2.1 (build 1) and current release 0.2.2 (build 1) share the bundle ID and Team ID `DG3SLRLF7A`. Neither declares `SUFeedURL`. The current executable supports `arm64` and requires macOS 14.0 or later.

Before this change, Duo returned `unknown` for 0.2.1.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected GitHub. With the app closed, the signed Release CLI upgraded 0.2.1 to 0.2.2 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 0.2.1 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

Duo uses the [GitHub release asset](https://github.com/nks-hub/nks-macpad/releases/download/v0.2.2/MacPad-0.2.2-arm64-f5e3ad69aa15.zip) and verifies the code signature and matching Team ID. I checked notarization separately with Gatekeeper in the VM.

Duo downloaded the full 554,362-byte archive in both the closed and running trials. That size matched the independent archive check. The channel verifier reported no delta. This run did not test reuse of downloads staged by the app.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the current GitHub release, with 12 items for 0.2.2. Section headings included “Added”, “Fixed”.

```text
changelog pane  source structured: 1 entries; newest 0.2.2: 12 items, headings ["Added", "Fixed"]; first items ["**Settings → Updates → Install updates a", "MacPad quits cleanly on SIGTERM (`kill`,", "Clean files restored at launch are read "]
```

## Nightly monitoring

The stable release check is `github:nks-hub/nks-macpad:stable` and the archive check is `install:github:nks-hub/nks-macpad:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
