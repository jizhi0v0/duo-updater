# Device Hub Pro

## Update detection

The [direct release](https://github.com/gitemre/device-hub-pro/releases) uses `io.github.gitemre.devicehubpro` with the [stable feed](https://github.com/gitemre/device-hub-pro/releases/latest/download/appcast.xml). Version 1.0.0 required macOS 26. The previous and current samples both require macOS 15. The feed treats Fixed as an ordinary list item. Use the structured GitHub history for release notes. Debug symbols are excluded from installation.

## 历史与实测

The feed and public key matched in samples back to 1.0.0 (build 1).

The previous release 1.3.0 (build 51) and current release 1.3.1 (build 53) share Team ID `34Z9KWNTT5`. The current executable supports `arm64` and requires macOS 15.0 or later.

Duo could already detect the update through the previous version’s embedded Sparkle feed.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected Sparkle. With the app closed, the signed Release CLI upgraded 1.3.0 to 1.3.1 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 1.3.0 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

The feed selects the [full archive](https://github.com/gitemre/device-hub-pro/releases/download/v1.3.1/DeviceHubPro-1.3.1.dmg). The current copy embeds EdDSA public key `1HfAzkKJDxjQ3BlRBd2/HjWiMNWDCB1BIoy4ekiCr/U=`.

In the closed and running trials, Duo downloaded the full 20,429,669-byte archive. That size matched the independent full-package check. The channel verifier found no applicable delta. Before launch, before the running upgrade and after restart, the app’s user cache and its `.sparkle` variant held no installer archive or app staged under `Installation`. Reuse of a staged download remains untested.

## Changelog

The changelog pane in `channel-verify` showed 8 versions from GitHub release history, with 1 item for 1.3.1. The upstream heading “Fixed” did not appear as a separate heading.

```text
changelog pane  recipe changelog:io.github.gitemre.devicehubpro:stable: 8 entries; newest 1.3.1: 1 items, headings []; first items ["Automatic adb server restarts now wait w"]
```

## Nightly monitoring

The stable archive check is `install:sparkle:io.github.gitemre.devicehubpro:stable`. The changelog check is `changelog:io.github.gitemre.devicehubpro:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
