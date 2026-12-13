# Live Translator

## Update detection

The [direct release](https://github.com/umutcetinkaya/live-translator/releases) uses `com.livetranslator.app`. The app’s [updater](https://github.com/umutcetinkaya/live-translator/blob/v0.2.3/src/update_check.py) checks GitHub releases. Select only a DMG with a v-prefixed version and the macOS suffix. The launcher starts a separate setup wizard on first run. During the running test both processes acquired new PIDs after `duo restart`. I closed the wizard after verification and did not download models or test translation.

The rule matches stable releases. Homebrew-managed copies and apps with a Mac App Store receipt keep their usual update sources.

## 历史与实测

The earliest sample was 0.0.1 (build 0.0.1). The previous release 0.2.3 (build 0.2.3) and current release 0.2.4 (build 0.2.4) share the bundle ID and Team ID `BD927P383Y`. Neither declares `SUFeedURL`. The current executable supports `arm64` and requires macOS 13.0 or later.

Before this change, Duo returned `unknown` for 0.2.3.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected GitHub. With the app closed, the signed Release CLI upgraded 0.2.3 to 0.2.4 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 0.2.3 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

Duo uses the [GitHub release asset](https://github.com/umutcetinkaya/live-translator/releases/download/v0.2.4/LiveTranslator-v0.2.4-macOS.dmg) and verifies the code signature and matching Team ID. I checked notarization separately with Gatekeeper in the VM.

Duo downloaded the full 1,408,609-byte archive in both the closed and running trials. That size matched the independent archive check. The channel verifier reported no delta. This run did not test reuse of downloads staged by the app.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the current GitHub release, with 5 items for 0.2.4. Section headings included “Fixed”, “Removed”.

```text
changelog pane  source structured: 1 entries; newest 0.2.4: 5 items, headings ["Fixed", "Removed"]; first items ["**Your speech level is remembered.** The", "**Settings no longer undo other changes.", "`make models` also downloads the Dutch a"]
```

## Nightly monitoring

The stable release check is `github:umutcetinkaya/live-translator:stable` and the archive check is `install:github:umutcetinkaya/live-translator:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
