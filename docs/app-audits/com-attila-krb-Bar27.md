# Bar27

## Update detection

The [direct release](https://github.com/ATTILA-KRB/bar27/releases) uses `com.attila-krb.Bar27`. Version 0.1.0 supplied only a ZIP. Version 0.2.1 offers a ZIP and DMG with the same app identity. Use the ZIP for continuity. Both the early sample and the latest version require macOS 27.

The rule matches stable releases. Homebrew-managed copies and apps with a Mac App Store receipt keep their usual update sources.

## 历史与实测

The earliest sample was 0.1.0 (build 1). The previous release 0.2.0 (build 2) and current release 0.2.1 (build 3) share the bundle ID and Team ID `5FMH389VS7`. Neither declares `SUFeedURL`. The current executable supports `arm64` and requires macOS 27.0 or later.

Before this change, Duo returned `unknown` for 0.2.0.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected GitHub. With the app closed, the signed Release CLI upgraded 0.2.0 to 0.2.1 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 0.2.0 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

Duo uses the [GitHub release asset](https://github.com/ATTILA-KRB/bar27/releases/download/v0.2.1/Bar27-0.2.1.zip) and verifies the code signature and matching Team ID. I checked notarization separately with Gatekeeper in the VM.

Duo downloaded the full 625,990-byte archive in both the closed and running trials. That size matched the independent archive check. The channel verifier reported no delta. This run did not test reuse of downloads staged by the app.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the current GitHub release, with 2 items for 0.2.1. The upstream heading “Fixed” did not appear as a separate heading.

```text
changelog pane  source structured: 1 entries; newest 0.2.1: 2 items, headings []; first items ["With "Also hide Spotlight" on, clicking ", "System icon positions are refreshed afte"]
```

## Nightly monitoring

The stable release check is `github:ATTILA-KRB/bar27:stable` and the archive check is `install:github:ATTILA-KRB/bar27:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
