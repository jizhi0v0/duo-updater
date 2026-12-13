# Dimmerly

## Update detection

The [direct release](https://github.com/olujicz/Dimmerly/releases) uses `rs.in.olujic.dimmerly` with the [stable feed](https://github.com/olujicz/Dimmerly/releases/latest/download/appcast.xml). The publisher offers a direct edition and a paid store edition. Supply the missing feed only for the direct edition. Copies with store receipts remain on the App Store route. GitHub provides the stable release history.

## 历史与实测

The early build 1.0.0 (build 1) declares neither `SUFeedURL` nor `SUPublicEDKey`. Use the official feed and retain the code signature and Team ID checks. I checked notarization separately with Gatekeeper in the VM. The older app has no embedded EdDSA key to use for verification. Version 1.4.2 also lacks the feed and key. Versions 1.5.0 and 1.5.1 contain Sparkle 2.10.1 and set `SURequireSignedFeed` to true, matching the [publisher’s settings](https://github.com/olujicz/Dimmerly/blob/v1.5.1/packaging/sparkle/SparkleInfo.plist).

The previous release 1.5.0 (build 16) and current release 1.5.1 (build 17) share Team ID `MN5C3DH647`. The current executable supports `x86_64 arm64` and requires macOS 15.0 or later.

Duo could already detect the update through the previous version’s embedded Sparkle feed. Version 1.0.0 had no feed and returned `unknown`.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected Sparkle. With the app closed, the signed Release CLI upgraded 1.5.0 to 1.5.1 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date. A second upgrade from 1.0.0 used Sparkle. The new copy then reported up to date through Sparkle.

With 1.0.0 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval. The same running upgrade and restart checks passed from 1.5.0 using the embedded feed.

## One-click installation

The feed selects the [full archive](https://github.com/olujicz/Dimmerly/releases/download/v1.5.1/Dimmerly-1.5.1.dmg). The current copy embeds EdDSA public key `uBzS4JVdd77vvi/dEWfuqL03ASPBfn6K1SqNRrLplcs=`.

In the closed and running trials, Duo downloaded the full 5,347,636-byte archive. That size matched the independent full-package check. The channel verifier found no applicable delta. Before launch, before the running upgrade and after restart, the app’s user cache and its `.sparkle` variant held no installer archive or app staged under `Installation`. Reuse of a staged download remains untested.

## Changelog

The changelog pane in `channel-verify` showed 15 versions from GitHub release history, with 21 items for 1.5.1. Section headings included “Added”, “Changed”, “Fixed”.

```text
changelog pane  recipe changelog:rs.in.olujic.dimmerly:stable: 15 entries; newest 1.5.1: 21 items, headings ["Added", "Changed", "Fixed"]; first items ["The direct download adds HiDPI for exter", "To remove the sizes Dimmerly added, choo", "With **Escape key only** enabled, use th"]
```

## Nightly monitoring

The stable archive check is `install:sparkle:rs.in.olujic.dimmerly:stable`. The separate check for the older copy without a key is `install:sparkle:rs.in.olujic.dimmerly:stable:legacy-no-key` and the feed check is `feed:rs.in.olujic.dimmerly`. The current check verifies the appcast signature as well as the archive signature. The legacy check does not assume an embedded key. The changelog check is `changelog:rs.in.olujic.dimmerly:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
