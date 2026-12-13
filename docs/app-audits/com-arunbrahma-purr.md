# Purr

## Update detection

The [direct release](https://github.com/iamarunbrahma/purr/releases) uses `com.arunbrahma.purr` with the [stable feed](https://github.com/iamarunbrahma/purr/releases/latest/download/appcast.xml). The 0.0.1 executable references the GitHub latest release API and declares no Sparkle feed. Version 0.0.2 supplies the official feed with ten Markdown bullets. The [GitHub release](https://github.com/iamarunbrahma/purr/releases/tag/v0.0.2) lists only four feature bullets. Keep the native feed notes and use the release page as a fallback when no notes are available.

## 历史与实测

The early build 0.0.1 (build 1) declares neither `SUFeedURL` nor `SUPublicEDKey`. Use the official feed and retain the code signature and Team ID checks. I checked notarization separately with Gatekeeper in the VM. The older app has no embedded EdDSA key to use for verification.

The previous release 0.0.1 (build 1) and current release 0.0.2 (build 2) share Team ID `5JCFRMC367`. The current executable supports `arm64` and requires macOS 14.0 or later.

Before this change, Duo returned `unknown` for 0.0.1.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected Sparkle. With the app closed, the signed Release CLI upgraded 0.0.1 to 0.0.2 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 0.0.1 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

The feed selects the [full archive](https://github.com/iamarunbrahma/purr/releases/download/v0.0.2/Purr.dmg). The current copy embeds EdDSA public key `hWFrNYdk51BteCnsr3R6uME95/JXyp6DS+U7zr3GUZk=`.

In the closed and running trials, Duo downloaded the full 11,704,423-byte archive. That size matched the independent full-package check. The channel verifier found no applicable delta. Before launch, before the running upgrade and after restart, the app’s user cache and its `.sparkle` variant held no installer archive or app staged under `Installation`. Reuse of a staged download remains untested.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the Sparkle feed, with 10 items for 0.0.2. The notes render as Markdown without separate section headings.

```text
changelog pane  source structured: 1 entries; newest 0.0.2: 10 items, headings [] (rendered as markdown); first items ["Dictation with Parakeet (English) or Whi", "Smart Typing, which types as you speak.", "Meeting notes from your mic and system a"]
```

## Nightly monitoring

The stable archive check is `install:sparkle:com.arunbrahma.purr:stable`. The separate check for the older copy without a key is `install:sparkle:com.arunbrahma.purr:stable:legacy-no-key` and the feed check is `feed:com.arunbrahma.purr`. The native release notes check is `coverage:com.arunbrahma.purr`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
