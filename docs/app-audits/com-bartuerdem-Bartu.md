# Bartu

## Update detection

The [direct release](https://github.com/bvrtu/bartu/releases) uses `com.bartuerdem.Bartu` with the [stable feed](https://github.com/bvrtu/bartu/releases/latest/download/appcast.xml). The feed has no displayable release notes. Use the stable GitHub release text. SHA256SUMS is a checksum list.

## 历史与实测

The feed and public key matched in samples back to 1.0.0 (build 1).

The previous release 1.3.0 (build 4) and current release 1.3.1 (build 5) share Team ID `QQV9M59A56`. The current executable supports `x86_64 arm64` and requires macOS 15.0 or later.

Duo could already detect the update through the previous version’s embedded Sparkle feed. The previous version showed no release notes in Duo.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected Sparkle. With the app closed, the signed Release CLI upgraded 1.3.0 to 1.3.1 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 1.3.0 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

The feed selects the [full archive](https://github.com/bvrtu/bartu/releases/download/v1.3.1/Bartu-1.3.1.dmg). The current copy embeds EdDSA public key `1SoEieTx99b0zOuT3BwZePHaHlZz01lIsGS4kX0kG3o=`.

In the closed and running trials, Duo downloaded the full 8,441,766-byte archive. That size matched the independent full-package check. The channel verifier found no applicable delta. Before launch, before the running upgrade and after restart, the app’s user cache and its `.sparkle` variant held no installer archive or app staged under `Installation`. Reuse of a staged download remains untested.

## Changelog

The changelog pane in `channel-verify` showed 5 versions from GitHub release history, with 2 items for 1.3.1. The upstream heading “What's new” did not appear as a separate heading.

```text
changelog pane  recipe changelog:com.bartuerdem.Bartu:stable: 5 entries; newest 1.3.1: 2 items, headings []; first items ["**New app icon.** A geometric B whose lo", "Notarized by Apple. Existing installs up"]
```

## Nightly monitoring

The stable archive check is `install:sparkle:com.bartuerdem.Bartu:stable`. The changelog check is `changelog:com.bartuerdem.Bartu:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
