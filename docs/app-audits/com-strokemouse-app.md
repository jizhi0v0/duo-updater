# StrokeMouse

## Installed copies

The direct app uses `com.strokemouse.app`.

Versions 0.0.1 (1), 0.0.41 (41) and 0.0.42 (42) share an ID, a macOS 14.0 minimum and an
EdDSA public key. None declares `SUFeedURL`. Version 0.0.1 has no Team.
The [developer’s release notes](https://github.com/Licoy/StrokeMouse/releases/tag/v0.0.42)
explain that self-signed copies through 0.0.39 require new Accessibility permission after the switch.
Even a valid archive signature cannot establish a Team for an existing self-signed copy.
The [0.0.40 release](https://github.com/Licoy/StrokeMouse/releases/tag/v0.0.40)
introduced Developer ID signing. The installed-version gate keeps self-signed releases through
0.0.39 detection-only and directs the user to install a signed release manually.
The regular Sparkle checks still apply to signed versions from 0.0.40 onward.

[UpdaterService](https://github.com/Licoy/StrokeMouse/blob/main/StrokeMouse/Core/Updates/UpdaterService.swift)
builds a platform-specific URL at runtime. `feed-discover` extracted the same
[arm64 feed](https://github.com/Licoy/StrokeMouse/releases/latest/download/appcast-arm64.xml)
from the binary. The feed held one item and omitted build 41, hence `installedBuildNotInFeed`.
The old app had no result before the feed was supplied. The catalog now selects the public
Apple Silicon release. No prerelease track appeared among the 41 releases examined.

## Installation and monitoring

The feed contains a signed 5,082,617-byte `StrokeMouse-macos-arm64.zip` and no patch.
The upstream service disables automatic downloads. Duo uses the public archive and verifies it
against the bundle’s key without reading Sparkle’s cache.
Monitoring covers `feed:com.strokemouse.app`, `install:sparkle:com.strokemouse.app:stable`
and `changelog:com.strokemouse.app:stable`. The appcast links to the release, so GitHub
supplies the structured history.

## 历史与实测

Checked the [official releases](https://github.com/Licoy/StrokeMouse/releases) on 2026-12-13 and 2026-12-14.
The original 0.0.39 (39) app has the `StrokeMouse Release` self-signed certificate and no Team.
The 0.0.40 (40) app uses Developer ID. The two have the same Sparkle public key.
Versions 0.0.40, 0.0.41 and 0.0.42 passed strict code signing and notarization checks with Team `395QP35ZGC`.
The [0.0.42 disk image](https://github.com/Licoy/StrokeMouse/releases/download/v0.0.42/StrokeMouse-macos-arm64.dmg) matched
the published SHA-256 digest `7e4a33497047bce35b78b8b3c30628dbb892acefaeac168e160ddb7e45e9ddb6`.

## Legacy installation check

In a macOS 27.2 VM, the 0.0.39 disk image matched GitHub’s SHA-256 digest.
Gatekeeper rejected the self-signed app. The test inspected the installed copy without launching it.
`duo check` detected 0.0.42. Both `duo install --dry-run` and a named `duo install --yes`
returned `outcome=skipped` and `applied=false` with the manual migration instruction.
The bundle kept version 0.0.39 and the original inode, with no backup and no running process.

## Changelog

On the original 0.0.39, 0.0.40 and 0.0.41 disk images, `channel-verify --expect stable` selected 0.0.42.

```text
changelog pane  recipe changelog:com.strokemouse.app:stable: 40 entries; newest 0.0.42: 6 items, headings ["Bug Fixes", "Features", "Other"]; first items ["**gestures**: 修复微信中指针窗口捕获被自身轨迹浮层阻断 ([3db", "**trackpad**: 修复多指轻点在锁定前抬指被拒绝 ([6b95c4b]", "**window**: 修复布局恢复记录与并发调整 ([1e4996b](htt"]
```

## VM upgrades

The signed Release CLI updated 0.0.40 (40) → 0.0.42 (42) in an Apple Silicon macOS 27.2 VM on 2026-12-14.
The closed copy stayed closed, and `duo check` changed from update available to up to date.
The second run began with the original release running. The old process did not quit normally. Duo left the window and process intact. After checking the exact path and PID, the tester ended only that test instance and reopened the upgraded app manually.
The new version stayed running for ten seconds. Both installs changed the inode, saved a backup
and passed strict code signing and notarization checks. No new installer appeared in the
inspected cache or application support folders during the running test.
Each upgrade downloaded 5,082,617 bytes.
