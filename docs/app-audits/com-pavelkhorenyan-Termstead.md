# Termstead

## Update detection

The [direct release](https://github.com/pkhorenyan/termstead/releases) uses `com.pavelkhorenyan.Termstead` with the [stable feed](https://github.com/pkhorenyan/termstead/releases/latest/download/appcast.xml). The feed supplies release notes with sections. The app includes the TermsteadVNC and TermsteadRDP XPC services.

## Version checks

The feed and public key matched in samples back to 0.1.0 (build 1).

The previous release 0.14.0 (build 19) and current release 0.15.0 (build 20) share Team ID `YHQLC8PBT3`. The current executable supports `x86_64 arm64` and requires macOS 14.0 or later.

Duo could already detect the update through the previous version’s embedded Sparkle feed.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected Sparkle. With the app closed, the signed Release CLI upgraded 0.14.0 to 0.15.0 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 0.14.0 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

The feed selects the [full archive](https://github.com/pkhorenyan/termstead/releases/download/v0.15.0/Termstead.dmg). The current copy embeds EdDSA public key `WsO0DkCLDrgfRanRXazRHCq56arZxa5YM6RH49WeJmA=`.

In the closed and running trials, Duo downloaded the full 20,765,035-byte archive. That size matched the independent full-package check. The channel verifier found no applicable delta. Before launch, before the running upgrade and after restart, the app’s user cache and its `.sparkle` variant held no installer archive or app staged under `Installation`. Reuse of a staged download remains untested.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the Sparkle feed, with 21 items for 0.15.0. Section headings included “Added”, “Changed”, “Fixed”.

```text
changelog pane  source structured: 1 entries; newest 0.15.0: 21 items, headings ["Added", "Changed", "Fixed"]; first items ["Enable optional horizontal scrolling in ", "Search terminal output across the broadc", "Receive native macOS notifications for S"]
```

## Nightly monitoring

The stable archive check is `install:sparkle:com.pavelkhorenyan.Termstead:stable`. `duo verify-install --full` passed. This was the first archive observation.
