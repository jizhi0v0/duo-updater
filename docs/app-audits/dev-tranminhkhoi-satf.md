# SATF

## Update detection

The [direct release](https://github.com/tran-minh-khoi/SATF/releases) uses `dev.tranminhkhoi.satf`. The [publisher](https://github.com/tran-minh-khoi/SATF) distributes a Windows installer beside the versioned Mac DMG. Select the DMG. The direct build also checks GitHub itself.

The rule matches stable releases. Homebrew-managed copies and apps with a Mac App Store receipt keep their usual update sources.

## 历史与实测

The earliest sample was 1.0.0 (build 1.0.0). The previous release 1.3.0 (build 1.3.0) and current release 1.3.1 (build 1.3.1) share the bundle ID and Team ID `3Q96WBQ4PG`. Neither declares `SUFeedURL`. The current executable supports `x86_64 arm64` and requires macOS 13.0 or later.

Before this change, Duo returned `unknown` for 1.3.0.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected GitHub. With the app closed, the signed Release CLI upgraded 1.3.0 to 1.3.1 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 1.3.0 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

Duo uses the [GitHub release asset](https://github.com/tran-minh-khoi/SATF/releases/download/v1.3.1/SATF-1.3.1.dmg) and verifies the code signature and matching Team ID. I checked notarization separately with Gatekeeper in the VM.

Duo downloaded the full 6,109,695-byte archive in both the closed and running trials. That size matched the independent archive check. The channel verifier reported no delta. This run did not test reuse of downloads staged by the app.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the current GitHub release, with 1 item for 1.3.1. Section headings included “What's new”.

```text
changelog pane  source structured: 1 entries; newest 1.3.1: 1 items, headings ["What\'s new"]; first items ["**Just shake, no key to hold**: drag a f"]
```

## Nightly monitoring

The stable release check is `github:tran-minh-khoi/SATF:stable` and the archive check is `install:github:tran-minh-khoi/SATF:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
