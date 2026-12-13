# AutoWindow

## Update detection

The [direct release](https://github.com/Carpe-Futurum/autowindow/releases) uses `nl.carpefuturum.autowindow`. Select the ZIP with a three-part release version. Exclude archives with a preview suffix.

The rule matches stable releases. Homebrew-managed copies and apps with a Mac App Store receipt keep their usual update sources.

## 历史与实测

The earliest sample was 0.1.0 (build 1). The previous release 0.1.8 (build 9) and current release 0.2.0 (build 10) share the bundle ID and Team ID `HXJ8R9W7P6`. Neither declares `SUFeedURL`. The current executable supports `x86_64 arm64` and requires macOS 14.0 or later.

Before this change, Duo returned `unknown` for 0.1.8.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected GitHub. With the app closed, the signed Release CLI upgraded 0.1.8 to 0.2.0 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 0.1.8 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

Duo uses the [GitHub release asset](https://github.com/Carpe-Futurum/autowindow/releases/download/v0.2.0/AutoWindow-0.2.0.zip) and verifies the code signature and matching Team ID. I checked notarization separately with Gatekeeper in the VM.

Duo downloaded the full 1,592,700-byte archive in both the closed and running trials. That size matched the independent archive check. The channel verifier reported no delta. This run did not test reuse of downloads staged by the app.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the current GitHub release, with 8 items for 0.2.0. Section headings included “New”, “Fixed”.

```text
changelog pane  source structured: 1 entries; newest 0.2.0: 8 items, headings ["New", "Fixed"]; first items ["**Save under an existing name.** Save Sn", "**Opens what's missing.** Restoring open", "**Chrome profiles.** Each Chrome window'"]
```

## Nightly monitoring

The stable release check is `github:Carpe-Futurum/autowindow:stable` and the archive check is `install:github:Carpe-Futurum/autowindow:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
