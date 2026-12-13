# Clipstack

## Update detection

The [direct release](https://github.com/chiranjeebhub/ClipStack/releases) uses `com.chiranjeebhub.clipstack` with the [stable feed](https://github.com/chiranjeebhub/ClipStack/releases/latest/download/appcast.xml). The feed detected updates but supplied no notes in Duo. GitHub has stable tags such as v1.3 and v1.3.3, so the changelog rule accepts both two- and three-component versions.

## 历史与实测

The feed and public key matched in samples back to 1.1 (build 202610210814).

The previous release 1.3.2 (build 202611142230) and current release 1.3.3 (build 202611171413) share Team ID `4TK5PNR392`. The current executable supports `x86_64 arm64` and requires macOS 14.0 or later.

Duo could already detect the update through the previous version’s embedded Sparkle feed. The previous version showed no release notes in Duo.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected Sparkle. With the app closed, the signed Release CLI upgraded 1.3.2 to 1.3.3 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 1.3.2 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

The feed selects the [full archive](https://github.com/chiranjeebhub/ClipStack/releases/download/v1.3.3/Clipstack-1.3.3.dmg). The current copy embeds EdDSA public key `WcMaK8VOTpKw9BBdKl6N6HkQ6JJN1O5Oh0QDlN99EfA=`.

In the closed and running trials, Duo downloaded the full 2,537,007-byte archive. That size matched the independent full-package check. The channel verifier found no applicable delta. Before launch, before the running upgrade and after restart, the app’s user cache and its `.sparkle` variant held no installer archive or app staged under `Installation`. Reuse of a staged download remains untested.

## Changelog

The changelog pane in `channel-verify` showed 7 versions from GitHub release history, with 1 item for 1.3.3. The pane showed no separate headings for this release.

```text
changelog pane  recipe changelog:com.chiranjeebhub.clipstack:stable: 7 entries; newest 1.3.3: 1 items, headings []; first items ["Search keeps up as you type, even with a"]
```

## Nightly monitoring

The stable archive check is `install:sparkle:com.chiranjeebhub.clipstack:stable`. The changelog check is `changelog:com.chiranjeebhub.clipstack:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
