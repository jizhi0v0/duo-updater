# AInnotator

## Update detection

The [direct release](https://github.com/porco-rs/ainnotator/releases) uses `de.leonschwahn.ainnotator`. Each stable release uses the fixed filename `AInnotator.dmg`. Compare the stable tag and take the asset URL from the same release.

The rule matches stable releases. Homebrew-managed copies and apps with a Mac App Store receipt keep their usual update sources.

## 历史与实测

The earliest sample was 0.1.0 (build 1). The previous release 0.1.0 (build 1) and current release 0.2.0 (build 2) share the bundle ID and Team ID `DLYUZB2S4C`. Neither declares `SUFeedURL`. The current executable supports `arm64` and requires macOS 26.0 or later.

Before this change, Duo returned `unknown` for 0.1.0.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected GitHub. With the app closed, the signed Release CLI upgraded 0.1.0 to 0.2.0 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 0.1.0 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

Duo uses the [GitHub release asset](https://github.com/porco-rs/ainnotator/releases/download/v0.2.0/AInnotator.dmg) and verifies the code signature and matching Team ID. I checked notarization separately with Gatekeeper in the VM.

Duo downloaded the full 1,372,053-byte archive in both the closed and running trials. That size matched the independent archive check. The channel verifier reported no delta. This run did not test reuse of downloads staged by the app.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the current GitHub release, with 4 items for 0.2.0. Section headings included “New: when the agent runs on another machine”.

```text
changelog pane  source structured: 1 entries; newest 0.2.0: 4 items, headings ["New: when the agent runs on another machine"]; first items ["It asks once for each machine, in the re", "It works through your own SSH setup: you", "If the machine doesn't take the copy, or"]
```

## Nightly monitoring

The stable release check is `github:porco-rs/ainnotator:stable` and the archive check is `install:github:porco-rs/ainnotator:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
