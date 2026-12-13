# Typeset

## Update detection

The [direct release](https://github.com/deeflect/typeset/releases) uses `com.deeflect.typeset`. The publisher has also described plans for a store edition. The rule takes the release version from the stable tag and selects the direct DMG.

The rule matches stable releases. Homebrew-managed copies and apps with a Mac App Store receipt keep their usual update sources.

## 历史与实测

The earliest sample was 1.0.1 (build 2). The previous release 1.1.0 (build 3) and current release 1.1.1 (build 4) share the bundle ID and Team ID `TU4GDL7YN2`. Neither declares `SUFeedURL`. The current executable supports `x86_64 arm64` and requires macOS 26.0 or later.

Before this change, Duo returned `unknown` for 1.1.0.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected GitHub. With the app closed, the signed Release CLI upgraded 1.1.0 to 1.1.1 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 1.1.0 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

Duo uses the [GitHub release asset](https://github.com/deeflect/typeset/releases/download/v1.1.1/Typeset-1.1.1.dmg) and verifies the code signature and matching Team ID. I checked notarization separately with Gatekeeper in the VM.

Duo downloaded the full 26,497,505-byte archive in both the closed and running trials. That size matched the independent archive check. The channel verifier reported no delta. This run did not test reuse of downloads staged by the app.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the current GitHub release, with 11 items for 1.1.1. Section headings included “Fixed”, “Changed”, “Install”.

```text
changelog pane  source structured: 1 entries; newest 1.1.1: 11 items, headings ["Fixed", "Changed", "Install"]; first items ["MDX documents with tab-attributed nested", "Live reload now stays accurate when an e", "Source edit mode: <kbd>⌘E</kbd> preview "]
```

## Nightly monitoring

The stable release check is `github:deeflect/typeset:stable` and the archive check is `install:github:deeflect/typeset:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
