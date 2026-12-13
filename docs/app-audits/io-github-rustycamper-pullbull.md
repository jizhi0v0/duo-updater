# PullBull

## Update detection

The [direct release](https://github.com/rustycamper/pullbull/releases) uses `io.github.rustycamper.pullbull` with the [stable feed](https://github.com/rustycamper/pullbull/releases/latest/download/appcast.xml). The regular and Homebrew ZIPs for 1.15.1 share the same ID, team, feed and public key. The feed selects the regular ZIP for direct updates. Homebrew keeps ownership of managed installations. The feed contains Markdown notes for multiple versions.

## Version checks

The feed and public key matched in samples back to 1.0.0 (build 1).

The previous release 1.15.0 (build 81) and current release 1.15.1 (build 82) share Team ID `98ZBCX6D7T`. The current executable supports `x86_64 arm64` and requires macOS 14.0 or later.

Duo could already detect the update through the previous version’s embedded Sparkle feed.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected Sparkle. With the app closed, the signed Release CLI upgraded 1.15.0 to 1.15.1 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 1.15.0 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

The feed selects the [full archive](https://github.com/rustycamper/pullbull/releases/download/v1.15.1/PullBull-1.15.1.zip). The current copy embeds EdDSA public key `TZkoCgwVTSz4sfynkmBwjdazGx0Mq2PB5ZyzZ353zM4=`.

In the closed and running trials, Duo downloaded the full 8,883,631-byte archive. That size matched the independent full-package check. The channel verifier found no applicable delta. Before launch, before the running upgrade and after restart, the app’s user cache and its `.sparkle` variant held no installer archive or app staged under `Installation`. Reuse of a staged download remains untested.

## Changelog

The changelog pane in `channel-verify` showed 20 versions from the Sparkle feed, with 7 items for 1.15.1. Section headings included “Clearer layers and colours”, “Fixes”.

```text
changelog pane  source structured: 20 entries; newest 1.15.1: 7 items, headings ["Clearer layers and colours", "Fixes"] (rendered as markdown); first items ["Clearer layers and colours", "Panels that float over the list, such as", "Fixes"]
```

## Nightly monitoring

The stable archive check is `install:sparkle:io.github.rustycamper.pullbull:stable`. `duo verify-install --full` passed. This was the first archive observation.
