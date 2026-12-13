# Farol

## Update detection

The [direct release](https://github.com/snowztech/farol/releases) uses `dev.farol.Farol` with the [stable feed](https://github.com/snowztech/farol/releases/latest/download/appcast.xml). The publisher also tags GhosttyKit dependencies as prereleases with the ghostty- prefix. Only stable Farol releases supply the changelog. The feed selects a ZIP.

## 历史与实测

The early build 0.1.1 (build 46) declares neither `SUFeedURL` nor `SUPublicEDKey`. Use the official feed and retain the code signature and Team ID checks. I checked notarization separately with Gatekeeper in the VM. The older app has no embedded EdDSA key to use for verification.

The previous release 0.74.0 (build 1163) and current release 0.75.0 (build 1170) share Team ID `X935Q2B2RF`. The current executable supports `arm64` and requires macOS 14.0 or later.

Duo could already detect the update through the previous version’s embedded Sparkle feed. Version 0.1.1 had no feed and returned `unknown`.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected Sparkle. With the app closed, the signed Release CLI upgraded 0.74.0 to 0.75.0 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date. A second upgrade from 0.1.1 used Sparkle. The new copy then reported up to date through Sparkle.

With 0.1.1 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval. The same running upgrade and restart checks passed from 0.74.0 using the embedded feed.

## One-click installation

The feed selects the [full archive](https://github.com/snowztech/farol/releases/download/v0.75.0/Farol.zip). The current copy embeds EdDSA public key `W35LvPDPqwRFtl8eT1HqPkOjqOv/XU7bwVd9e5CbADs=`.

In the closed and running trials, Duo downloaded the full 16,853,434-byte archive. That size matched the independent full-package check. The channel verifier found no applicable delta. Before launch, before the running upgrade and after restart, the app’s user cache and its `.sparkle` variant held no installer archive or app staged under `Installation`. Reuse of a staged download remains untested.

## Changelog

The changelog pane in `channel-verify` showed 38 versions from GitHub release history, with 4 items for 0.75.0. Section headings included “Added”, “Changed”, “Fixed”.

```text
changelog pane  recipe changelog:dev.farol.Farol:stable: 38 entries; newest 0.75.0: 4 items, headings ["Added", "Changed", "Fixed"]; first items ["Farol for iPhone shows how long each ses", "Notifications and the Live Activity reac", "Scroll bars are drawn in your theme: a s"]
```

## Nightly monitoring

The stable archive check is `install:sparkle:dev.farol.Farol:stable`. The separate check for the older copy without a key is `install:sparkle:dev.farol.Farol:stable:legacy-no-key` and the feed check is `feed:dev.farol.farol`. The changelog check is `changelog:dev.farol.Farol:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
