# Splat

## Update detection

The [direct release](https://github.com/sventmueller/splat/releases) uses `local.splat` with the [stable feed](https://raw.githubusercontent.com/sventmueller/splat/main/dist/appcast.xml). The release embeds Sparkle. Source builds can have a different signing identity. SplatDecoder and SparkleInstaller are bundled XPC services. The current feed points to a complete archive in the repository’s dist directory.

## 历史与实测

The early build 1.0.2 (build 1.0.2) declares neither `SUFeedURL` nor `SUPublicEDKey`. Use the official feed and retain the code signature and Team ID checks. I checked notarization separately with Gatekeeper in the VM. The older app has no embedded EdDSA key to use for verification.

The previous release 1.0.20 (build 1.0.20) and current release 1.0.21 (build 1.0.21) share Team ID `R5F5FUKVSD`. The current executable supports `x86_64 arm64` and requires macOS 14.0 or later.

Duo could already detect the update through the previous version’s embedded Sparkle feed. Version 1.0.2 had no feed and returned `unknown`.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected Sparkle. With the app closed, the signed Release CLI upgraded 1.0.20 to 1.0.21 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date. A second upgrade from 1.0.2 used Sparkle. The new copy then reported up to date through Sparkle.

With 1.0.2 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval. The same running upgrade and restart checks passed from 1.0.20 using the embedded feed.

## One-click installation

The feed selects the [full archive](https://raw.githubusercontent.com/sventmueller/splat/main/dist/Splat-1.0.21.dmg). The current copy embeds EdDSA public key `21sUy80rKTKlgQLPk+T7UrAkoqVQ+VV+6rfHKVAL4EU=`.

In the closed and running trials, Duo downloaded the full 13,727,044-byte archive. That size matched the independent full-package check. The channel verifier found no applicable delta. Before launch, before the running upgrade and after restart, the app’s user cache and its `.sparkle` variant held no installer archive or app staged under `Installation`. Reuse of a staged download remains untested.

## Changelog

The changelog pane in `channel-verify` showed 19 versions from GitHub release history, with 2 items for 1.0.21. The upstream heading “New” did not appear as a separate heading.

```text
changelog pane  recipe changelog:local.splat:stable: 19 entries; newest 1.0.21: 2 items, headings []; first items ["**Less memory.** When macOS runs short o", "**Smaller app.** Pictures are scaled wit"]
```

## Nightly monitoring

The stable archive check is `install:sparkle:local.splat:stable`. The separate check for the older copy without a key is `install:sparkle:local.splat:stable:legacy-no-key` and the feed check is `feed:local.splat`. The changelog check is `changelog:local.splat:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
