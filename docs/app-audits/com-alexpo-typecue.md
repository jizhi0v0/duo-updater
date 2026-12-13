# TypeCue

## Update detection

The [direct release](https://github.com/alexpolonsky/TypeCue/releases) uses `com.alexpo.typecue`. The stable release uses the fixed filename `TypeCue.dmg`. Its video demo is ineligible.

The rule matches stable releases. Homebrew-managed copies and apps with a Mac App Store receipt keep their usual update sources.

## 历史与实测

The earliest sample was 0.1.0 (build 1). The previous release 0.1.0 (build 1) and current release 0.1.1 (build 2) share the bundle ID and Team ID `TK8UD5BXJM`. Neither declares `SUFeedURL`. The current executable supports `x86_64 arm64` and requires macOS 14.0 or later.

Before this change, Duo returned `unknown` for 0.1.0.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected GitHub. With the app closed, the signed Release CLI upgraded 0.1.0 to 0.1.1 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 0.1.0 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

Duo uses the [GitHub release asset](https://github.com/alexpolonsky/TypeCue/releases/download/v0.1.1/TypeCue.dmg) and verifies the code signature and matching Team ID. I checked notarization separately with Gatekeeper in the VM.

Duo downloaded the full 1,049,334-byte archive in both the closed and running trials. That size matched the independent archive check. The channel verifier reported no delta. This run did not test reuse of downloads staged by the app.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the current GitHub release, with 2 items for 0.1.1. The pane showed no separate headings for this release.

```text
changelog pane  source structured: 1 entries; newest 0.1.1: 2 items, headings []; first items ["Spaces, tabs, and line breaks resolved t", "Typing runs now hold a latency-critical "]
```

## Nightly monitoring

The stable release check is `github:alexpolonsky/TypeCue:stable` and the archive check is `install:github:alexpolonsky/TypeCue:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
