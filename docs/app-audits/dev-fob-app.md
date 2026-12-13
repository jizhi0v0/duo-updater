# fob

## Update detection

The [direct release](https://github.com/olivierzol/fob/releases) uses `dev.fob.app`. The [publisher](https://github.com/olivierzol/fob) offers a Homebrew tap and source builds. Ad hoc local builds lack the same developer identity and cannot automatically move to the signed release. Release 0.9.0 supplied no assets, so it offers no install URL.

The rule matches stable releases. Homebrew-managed copies and apps with a Mac App Store receipt keep their usual update sources.

## 历史与实测

The earliest sample was 0.3.0 (build 4). The previous release 0.17.4 (build 30) and current release 0.17.5 (build 31) share the bundle ID and Team ID `MXL873J84V`. Neither declares `SUFeedURL`. The current executable supports `arm64` and requires macOS 13.0 or later.

Before this change, Duo returned `unknown` for 0.17.4.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected GitHub. With the app closed, the signed Release CLI upgraded 0.17.4 to 0.17.5 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 0.17.4 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

Duo uses the [GitHub release asset](https://github.com/olivierzol/fob/releases/download/v0.17.5/fob-0.17.5.zip) and verifies the code signature and matching Team ID. I checked notarization separately with Gatekeeper in the VM.

Duo downloaded the full 1,351,256-byte archive in both the closed and running trials. That size matched the independent archive check. The channel verifier reported no delta. This run did not test reuse of downloads staged by the app.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the current GitHub release, with 2 items for 0.17.5. The upstream heading “Clearer policy-store message (#46)” did not appear as a separate heading.

```text
changelog pane  source structured: 1 entries; newest 0.17.5: 2 items, headings []; first items ["A wording fix.", "fob printed `[fob] policy store: files ("]
```

## Nightly monitoring

The stable release check is `github:olivierzol/fob:stable` and the archive check is `install:github:olivierzol/fob:stable`. `duo verify` and `duo verify-install --full` passed. This was the first archive observation.
