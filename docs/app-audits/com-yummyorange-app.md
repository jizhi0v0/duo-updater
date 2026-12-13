# YummyOrange

## Update detection

The [direct release](https://github.com/furqan4545/yummyorange/releases) uses `com.yummyorange.app`. The executable also checks for yt-dlp releases. Those update a separate tool. Select only the fixed-name DMG from YummyOrange’s own stable releases.

The rule matches stable releases. Homebrew-managed copies and apps with a Mac App Store receipt keep their usual update sources.

## 历史与实测

The earliest sample was 1.0.11 (build 12). The previous release 1.0.13 (build 14) and current release 1.0.14 (build 15) share the bundle ID and Team ID `37P86CG9SS`. Neither declares `SUFeedURL`. The current executable supports `arm64` and requires macOS 13.0 or later.

Before this change, Duo returned `unknown` for 1.0.13.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected GitHub. With the app closed, the signed Release CLI upgraded 1.0.13 to 1.0.14 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 1.0.13 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

Duo uses the [GitHub release asset](https://github.com/furqan4545/yummyorange/releases/download/v1.0.14/YummyOrange.dmg) and verifies the code signature and matching Team ID. I checked notarization separately with Gatekeeper in the VM.

Duo downloaded the full 4,799,635-byte archive in both the closed and running trials. That size matched the independent archive check. The channel verifier reported no delta. This run did not test reuse of downloads staged by the app.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the current GitHub release, with 3 items for 1.0.14. The pane showed no separate headings for this release.

```text
changelog pane  source structured: 1 entries; newest 1.0.14: 3 items, headings []; first items ["Rest the pointer on the notch and the Cl", "**Download:** YummyOrange.dmg below (not", "Full notes: https://yummyorange.com/rele"]
```

## Nightly monitoring

The stable release check is `github:furqan4545/yummyorange:stable` and the archive check is `install:github:furqan4545/yummyorange:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
