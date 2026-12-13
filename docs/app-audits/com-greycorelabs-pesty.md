# Pesty

## Update detection

The [direct release](https://github.com/momenbasel/pesty/releases) uses `com.greycorelabs.pesty`. The [publisher](https://github.com/momenbasel/pesty#install) distinguishes direct, Homebrew and Mac App Store installs. The sandboxed store copy lacks direct paste and stays on the App Store route.

The rule matches stable releases. Homebrew-managed copies and apps with a Mac App Store receipt keep their usual update sources.

## 历史与实测

The earliest sample was 1.0.0 (build 1). The previous release 1.3.0 (build 9) and current release 1.4.0 (build 10) share the bundle ID and Team ID `H3WXHVTP97`. Neither declares `SUFeedURL`. The current executable supports `x86_64 arm64` and requires macOS 14.0 or later.

Before this change, Duo returned `unknown` for 1.3.0.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected GitHub. With the app closed, the signed Release CLI upgraded 1.3.0 to 1.4.0 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 1.3.0 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

Duo uses the [GitHub release asset](https://github.com/momenbasel/pesty/releases/download/v1.4.0/Pesty-1.4.0.dmg) and verifies the code signature and matching Team ID. I checked notarization separately with Gatekeeper in the VM.

Duo downloaded the full 2,378,091-byte archive in both the closed and running trials. That size matched the independent archive check. The channel verifier reported no delta. This run did not test reuse of downloads staged by the app.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the current GitHub release, with 8 items for 1.4.0. Section headings included “Added”, “Changed”, “Fixed”.

```text
changelog pane  source structured: 1 entries; newest 1.4.0: 8 items, headings ["Added", "Changed", "Fixed"]; first items ["Return, Command-C and the card menu past", "The Paste Bar can be filtered by clip ty", "Simplified Chinese, with translations by"]
```

## Nightly monitoring

The stable release check is `github:momenbasel/pesty:stable` and the archive check is `install:github:momenbasel/pesty:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
