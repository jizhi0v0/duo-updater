# ItsPaint

## Update detection

The [direct release](https://github.com/joshlin2201/itspaint/releases) uses `com.joshlin.itspaint`. The [publisher](https://github.com/joshlin2201/itspaint) distributes App Store and direct editions. The current ZIP and DMG have the same ID, version and team. Select only the DMG. The 0.10.0 and 0.11.0 prereleases used different signing identities. The first lacked a Team ID, and the second used the release team. The sampled stable builds from 0.12.0 onward were signed. No ongoing preview track was evident. Version 0.10.0 requires a manual move to a signed build because it cannot pass the same-team check. The digest-only route for unsigned targets does not apply to the signed release.

The rule matches stable releases. Homebrew-managed copies and apps with a Mac App Store receipt keep their usual update sources.

## 历史与实测

The earliest sample was 0.12.0 (build 4). The previous release 0.24.0 (build 23) and current release 0.25.0 (build 24) share the bundle ID and Team ID `H87MY889P5`. Neither declares `SUFeedURL`. The current executable supports `x86_64 arm64` and requires macOS 14.0 or later.

Before this change, Duo returned `unknown` for 0.24.0.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected GitHub. With the app closed, the signed Release CLI upgraded 0.24.0 to 0.25.0 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 0.24.0 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

Duo uses the [GitHub release asset](https://github.com/joshlin2201/itspaint/releases/download/v0.25.0/ItsPaint-0.25.0.dmg) and verifies the code signature and matching Team ID. I checked notarization separately with Gatekeeper in the VM.

Duo downloaded the full 3,794,468-byte archive in both the closed and running trials. That size matched the independent archive check. The channel verifier reported no delta. This run did not test reuse of downloads staged by the app.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the current GitHub release, with 10 items for 0.25.0. Section headings included “What's Changed”.

```text
changelog pane  source structured: 1 entries; newest 0.25.0: 10 items, headings ["What\'s Changed"]; first items ["docs: TESTING.md opens with 596 tests, n", "Notarise with the App Store Connect API ", "docs: 3.75 MB and from: 0.24.0, after th"]
```

## Nightly monitoring

The stable release check is `github:joshlin2201/itspaint:stable` and the archive check is `install:github:joshlin2201/itspaint:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
