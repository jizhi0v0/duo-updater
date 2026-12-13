# Fader

## Update detection

The [direct release](https://github.com/pantafive/fader/releases) uses `dev.pantafive.fader` with the [stable feed](https://github.com/pantafive/fader/releases/latest/download/appcast.xml). The publisher offers a fixed-name DMG, a versioned DMG and debug symbols. The feed points to the versioned DMG and has no embedded changelog. Use the GitHub release history.

## 历史与实测

Versions 0.2.0, 0.8.0 and 0.9.0 lack a feed and public key and report build 1. Comparing that build directly with Sparkle’s 0.23.0 would suppress the update. Compare the release version against the stable GitHub tag and select only the versioned DMG. Version 0.10.0 already carries the feed and current key, so Sparkle takes priority for that copy.

The previous release 0.22.2 (build 0.22.2) and current release 0.23.0 (build 0.23.0) share Team ID `7T47AFG34U`. The current executable supports `x86_64 arm64` and requires macOS 15.0 or later.

Duo could already detect the update through the previous version’s embedded Sparkle feed. Version 0.2.0 had no feed and returned `unknown`. The previous version showed no release notes in Duo.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected Sparkle. With the app closed, the signed Release CLI upgraded 0.22.2 to 0.23.0 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date. A second upgrade from 0.2.0 used GitHub. The new copy then reported up to date through Sparkle.

With 0.2.0 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval. The same running upgrade and restart checks passed from 0.22.2 using the embedded feed.

## One-click installation

The feed selects the [full archive](https://github.com/pantafive/fader/releases/download/v0.23.0/Fader-0.23.0.dmg). The current copy embeds EdDSA public key `3cef7r4OkA/JzT0mtC4PYiqvEv/FxsHcv5diLZgbH8c=`.

In the closed and running trials, Duo downloaded the full 2,510,926-byte archive. That size matched the independent full-package check. The channel verifier found no applicable delta. Before launch, before the running upgrade and after restart, the app’s user cache and its `.sparkle` variant held no installer archive or app staged under `Installation`. Reuse of a staged download remains untested.

## Changelog

The changelog pane in `channel-verify` showed 17 versions from GitHub release history, with 1 item for 0.23.0. The upstream heading “What's Changed” did not appear as a separate heading.

```text
changelog pane  recipe changelog:dev.pantafive.fader:stable: 17 entries; newest 0.23.0: 1 items, headings []; first items ["feat: pin apps before they play"]
```

## Nightly monitoring

The stable archive check is `install:sparkle:dev.pantafive.fader:stable`. The older copy uses `github:pantafive/fader:stable` for version checks and `install:github:pantafive/fader:stable` for the archive. The changelog check is `changelog:dev.pantafive.fader:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
