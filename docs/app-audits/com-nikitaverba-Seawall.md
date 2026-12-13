# Seawall

## Update detection

The [direct release](https://github.com/NikOneZ1/seawall/releases) uses `com.nikitaverba.Seawall` with the [stable feed](https://seawall.work/appcast.xml). The publisher hosts the feed on a separate domain. It points to the versioned DMG and contains no embedded notes. Use GitHub for the release history. Local source builds were outside the test scope.

## 历史与实测

The feed and public key matched in samples back to 1.0.0 (build 54).

The previous release 1.0.0 (build 54) and current release 1.0.1 (build 64) share Team ID `V72BP3G2T2`. The current executable supports `arm64` and requires macOS 14.0 or later.

Duo could already detect the update through the previous version’s embedded Sparkle feed. The previous version showed no release notes in Duo.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected Sparkle. With the app closed, the signed Release CLI upgraded 1.0.0 to 1.0.1 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 1.0.0 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

The feed selects the [full archive](https://github.com/NikOneZ1/seawall/releases/download/v1.0.1/Seawall-1.0.1.dmg). The current copy embeds EdDSA public key `PUrEyEZBVx5FJ7UEz2y/OAbMLDaUNKp4DCeFdwd82Bs=`.

In the closed and running trials, Duo downloaded the full 3,095,840-byte archive. That size matched the independent full-package check. The channel verifier found no applicable delta. Before launch, before the running upgrade and after restart, the app’s user cache and its `.sparkle` variant held no installer archive or app staged under `Installation`. Reuse of a staged download remains untested.

## Changelog

The changelog pane in `channel-verify` showed 2 versions from GitHub release history, with 6 items for 1.0.1. The pane showed no separate headings for this release.

```text
changelog pane  recipe changelog:com.nikitaverba.Seawall:stable: 2 entries; newest 1.0.1: 6 items, headings []; first items ["One calm look everywhere: black and whit", "The menu, the welcome and the blocked pa", "Lists show their colour as a small dot; "]
```

## Nightly monitoring

The stable archive check is `install:sparkle:com.nikitaverba.Seawall:stable`. The changelog check is `changelog:com.nikitaverba.Seawall:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
