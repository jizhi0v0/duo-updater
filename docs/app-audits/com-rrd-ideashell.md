# 闪念贝壳 (ideaShell for China)

## Coverage and detection

The [China download page](https://ideashell.cn/download.html) offers a stable Apple Silicon build with bundle ID `com.rrd.ideashell`. [Homebrew ideashell-cn](https://formulae.brew.sh/cask/ideashell-cn) names its managed copy `ideaShell CN.app`. The [China release feed](https://static.ideashell.cn/desktop/stable/darwin/arm64/RELEASES.json) lists entries from oldest to newest. Duo uses `currentRelease` only when an `updateTo` entry ties that version to the matching ZIP for China.

The [international feed](https://static.ideashell.com/desktop/stable/darwin/arm64/RELEASES.json) offered 2026.1209.18 under a separate `us` path. The app in that ZIP has ID `com.rrd.ideashell.global` and is outside this rule. The neighboring x64, beta and alpha feeds for China returned HTTP 404.

## Installation

The public arm64 ZIP must use the declared release number in its directory and filename and include the `cn` path segment. No checksum or patch was present in the feed. Duo compares marketing versions and verifies app identity and signature before replacing the installed copy.

## Changelog

The 42 entries checked in the China feed had empty `notes` fields. No public history matching the Mac release numbers surfaced.

## 历史与实测

The China distribution ZIPs for 0.9.41 and 2026.1209.16 shared the same app identity and required macOS 12.0. The marketing version matched the build in both samples. The older archive layout lacked the `cn` segment. That layout is excluded from the selection of new releases.

An Apple Silicon macOS 27.2 VM verified 2026.1209.16 on 2026-12-14. The arm64 app passed strict signature and Gatekeeper checks with team `4FLS5C3V6T`.

The [2026.1209.10 ZIP](https://static.ideashell.cn/desktop/artifacts/stable/darwin/arm64/2026.1209.10/cn/ideaShell-darwin-arm64-2026.1209.10.zip) passed the same signature and Gatekeeper checks. The signed Release CLI found no bundled Sparkle, Electron or MyGo configuration. The vendor probe selected 2026.1209.16. With the app closed, Duo installed the new ZIP in place and verified the backup, signature and current release.

With the app running, Duo again installed the 154,267,319-byte ZIP. After restart, the original PID 37341 exited and PID 37440 remained active. Code signature, notarization, backup and current version checks passed. The release notes pane was empty in both rounds.

## Nightly verification

`vendor:com.rrd.ideashell:stable` returned 2026.1209.16. Full installer verification matched the ZIP's identity, team and version to the in-place installation.

## Reproduction

In an isolated Apple Silicon VM copy the China edition to the Applications folder. Run `channel-verify <app-path> --expect stable` and verify the update URL contains the selected version and the China directory. Run `duo install com.rrd.ideashell --yes --json` and check the backup and version after restarting a running copy.
