# Coincide

## Update detection

The [direct release](https://github.com/apoorvdarshan/coincide/releases) uses `com.apoorvdarshan.coincide`. Each release offers a fixed-name DMG and a versioned DMG. Use the versioned file. The [built-in updater](https://github.com/apoorvdarshan/coincide/blob/v0.1.5/App/Updater.swift) defaults to automatic updates and can restart the app when the window closes. A Homebrew tap is also available.

The rule matches stable releases. Homebrew-managed copies and apps with a Mac App Store receipt keep their usual update sources.

## 历史与实测

The earliest sample was 0.1.0 (build 1). The previous release 0.1.5 (build 6) and current release 0.1.6 (build 7) share the bundle ID and Team ID `23RV7FYH36`. Neither declares `SUFeedURL`. The current executable supports `x86_64 arm64` and requires macOS 26.0 or later.

Before this change, Duo returned `unknown` for 0.1.5.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected GitHub. With the app closed, the signed Release CLI upgraded 0.1.5 to 0.1.6 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 0.1.5 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval. I temporarily paused the app’s own automatic updater for this run and restored the original preference afterward.

## One-click installation

Duo uses the [GitHub release asset](https://github.com/apoorvdarshan/coincide/releases/download/v0.1.6/Coincide-0.1.6.dmg) and verifies the code signature and matching Team ID. I checked notarization separately with Gatekeeper in the VM.

Duo downloaded the full 4,458,144-byte archive in both the closed and running trials. That size matched the independent archive check. The channel verifier reported no delta. This run did not test reuse of downloads staged by the app.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the current GitHub release, with 4 items for 0.1.6. The pane showed no separate headings for this release.

```text
changelog pane  source structured: 1 entries; newest 0.1.6: 4 items, headings []; first items ["**Fewer real emails in Junk.** Three kin", "**Look-alike domains are still caught.**", "Coincide is now released under the MIT l"]
```

## Nightly monitoring

The stable release check is `github:apoorvdarshan/coincide:stable` and the archive check is `install:github:apoorvdarshan/coincide:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
