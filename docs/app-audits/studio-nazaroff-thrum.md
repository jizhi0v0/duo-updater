# Thrum

## Update detection

The [direct release](https://github.com/aonetimeusername/thrum/releases) uses `studio.nazaroff.thrum`. The executable refers to the GitHub latest release API. Select only `Thrum.dmg` and ignore the adjacent checksum file.

The rule matches stable releases. Homebrew-managed copies and apps with a Mac App Store receipt keep their usual update sources.

## 历史与实测

The earliest sample was 1.0.0 (build 4). The previous release 1.1.3 (build 32) and current release 1.1.4 (build 72) share the bundle ID and Team ID `PJC7K6A3U5`. Neither declares `SUFeedURL`. The current executable supports `x86_64 arm64` and requires macOS 14.2 or later.

Before this change, Duo returned `unknown` for 1.1.3.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected GitHub. With the app closed, the signed Release CLI upgraded 1.1.3 to 1.1.4 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 1.1.3 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

Duo uses the [GitHub release asset](https://github.com/aonetimeusername/thrum/releases/download/v1.1.4/Thrum.dmg) and verifies the code signature and matching Team ID. I checked notarization separately with Gatekeeper in the VM.

Duo downloaded the full 3,225,600-byte archive in both the closed and running trials. That size matched the independent archive check. The channel verifier reported no delta. This run did not test reuse of downloads staged by the app.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the current GitHub release, with 24 items for 1.1.4. The pane showed no separate headings for this release.

```text
changelog pane  source structured: 1 entries; newest 1.1.4: 24 items, headings []; first items ["**Thrum now picks up a Magic Trackpad sw", "**Game zones:**", "Going straight from one remembered game "]
```

## Nightly monitoring

The stable release check is `github:aonetimeusername/thrum:stable` and the archive check is `install:github:aonetimeusername/thrum:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
