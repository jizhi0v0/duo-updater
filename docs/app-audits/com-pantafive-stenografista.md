# Stenografista

## Update detection

The [direct release](https://github.com/pantafive/stenografista/releases) uses `com.pantafive.stenografista` with the [stable feed](https://dl.stenografista.com/appcast.xml). The feed selects the arm64 build and has no embedded release notes. Different tags publish DMGs with the same name. Use the full URL in the feed and read the release history from GitHub.

## 历史与实测

The feed and public key matched in samples back to 1.20.0 (build 1.20.0).

The previous release 1.25.1 (build 1.25.1) and current release 1.26.0 (build 1.26.0) share Team ID `7T47AFG34U`. The current executable supports `arm64` and requires macOS 14.2 or later.

Duo could already detect the update through the previous version’s embedded Sparkle feed. The previous version showed no release notes in Duo.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected Sparkle. With the app closed, the signed Release CLI upgraded 1.25.1 to 1.26.0 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 1.25.1 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

The feed selects the [full archive](https://github.com/pantafive/stenografista/releases/download/v1.26.0/Stenografista.dmg). The current copy embeds EdDSA public key `43pDxArajgalleP6zQFsVIBMaL7OggGYJuIgiQPMvtk=`.

In the closed and running trials, Duo downloaded the full 15,021,841-byte archive. That size matched the independent full-package check. The channel verifier found no applicable delta. Before launch, before the running upgrade and after restart, the app’s user cache and its `.sparkle` variant held no installer archive or app staged under `Installation`. Reuse of a staged download remains untested.

## Changelog

The changelog pane in `channel-verify` showed 11 versions from GitHub release history, with 2 items for 1.26.0. The upstream heading “What's Changed” did not appear as a separate heading.

```text
changelog pane  recipe changelog:com.pantafive.stenografista:stable: 11 entries; newest 1.26.0: 2 items, headings []; first items ["feat: install an update in one click", "ci: run tests only when code changes and"]
```

## Nightly monitoring

The stable archive check is `install:sparkle:com.pantafive.stenografista:stable`. The changelog check is `changelog:com.pantafive.stenografista:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
