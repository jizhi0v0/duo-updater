# Rilmazafone

## Update detection

The [direct release](https://github.com/kageroumado/rilmazafone/releases) uses `glass.kagerou.rilmazafone`. The direct edition includes CLI and publishing features that differ from the [store variant](https://github.com/kageroumado/rilmazafone/blob/HEAD/REFERENCE.md#build-variants). The first release used `1.0`, followed by tags such as `v2.9` and `v2.11.0`. Accept two or three version components and exclude debug symbols.

The rule matches stable releases. Homebrew-managed copies and apps with a Mac App Store receipt keep their usual update sources.

## 历史与实测

The earliest sample was 1.0 (build 1). The previous release 2.10.0 (build 17) and current release 2.11.0 (build 18) share the bundle ID and Team ID `52K336H235`. Neither declares `SUFeedURL`. The current executable supports `arm64` and requires macOS 26.0 or later.

Before this change, Duo returned `unknown` for 2.10.0.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected GitHub. With the app closed, the signed Release CLI upgraded 2.10.0 to 2.11.0 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 2.10.0 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

Duo uses the [GitHub release asset](https://github.com/kageroumado/rilmazafone/releases/download/v2.11.0/Rilmazafone-2.11.0.dmg) and verifies the code signature and matching Team ID. I checked notarization separately with Gatekeeper in the VM.

Duo downloaded the full 5,309,669-byte archive in both the closed and running trials. That size matched the independent archive check. The channel verifier reported no delta. This run did not test reuse of downloads staged by the app.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the current GitHub release, with 2 items for 2.11.0. The pane showed no separate headings for this release.

```text
changelog pane  source structured: 1 entries; newest 2.11.0: 2 items, headings []; first items ["**Download:** [Rilmazafone-2.11.0.dmg](h", "The install stage re-registers the insta"]
```

## Nightly monitoring

The stable release check is `github:kageroumado/rilmazafone:stable` and the archive check is `install:github:kageroumado/rilmazafone:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
