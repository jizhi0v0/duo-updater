# HagimiMonitor

## Installed copies

The [upstream Xcode project](https://github.com/Acerola-1/hagimi-monitor/blob/v1.8.5/hagimi-monitor.xcodeproj/project.pbxproj)
has separate direct and Mac App Store targets. Only the direct build includes
[the Sparkle update service](https://github.com/Acerola-1/hagimi-monitor/blob/v1.8.5/HagimiMonitor/UpdateService.swift).
All 92 public releases inspected used stable `v` tags with numeric components.

| Installed copy | Evidence | Update path |
|---|---|---|
| Early GitHub releases, `com.acerola.hagimi-monitor` | v0.1.0 reports short version 1.0 and v0.2.0 reports 0.2.0. Both have build 1, require macOS 26.4, lack a Team ID and fail strict verification. | The GitHub rule links to the release page. The missing Team prevents a trusted cross-ID replacement. |
| [Mac App Store](https://apps.apple.com/app/hagimimonitor/id6792169908) | Apple’s China storefront returned `mac-software`, version 1.8.6 and the same original ID while the direct release was 1.8.5. | The store handles updates. GitHub skips store copies. Only the direct ID gets a Sparkle feed and a changelog recipe. |
| Early `com.acerola.hagimi-monitor.direct` | 0.5.0 and 0.9.3 report build 1 and require macOS 26.4 and 15.0 respectively. Both lack a feed, public key and Team ID. Both fail strict verification. | The catalog supplies the official feed for detection. Without an installed Team or update key, users need to install a signed build manually. |
| Signed `.direct` builds | 0.9.10, 1.8.4 and 1.8.5 share a feed, EdDSA public key and Team ID. All require macOS 15.0. | The embedded Sparkle feed supplies the public release. The installer checks the archive and app signatures. |

## Installation and monitoring

The [Sparkle configuration](https://github.com/Acerola-1/hagimi-monitor/blob/v1.8.5/Config/SparkleInfo.plist)
matched the live [appcast](https://acerola-1.github.io/hagimi-monitor/appcast.xml).
It listed one arm64 release for macOS 15.0, with a signed 6,622,469-byte `HagimiMonitor-v1.8.5.zip`.
Both 0.9.10 and 1.8.4 ship `Autoupdate` with `BinaryDelta` and `bspatch`.
The feed offered no delta. Duo fetches the full public archive without using device allocation or Sparkle’s local cache.

| Nightly check | Scope |
|---|---|
| `github:Acerola-1/hagimi-monitor:stable` | Public version for non-store installations with the original ID |
| `feed:com.acerola.hagimi-monitor.direct` | Feed missing from early direct builds |
| `install:sparkle:com.acerola.hagimi-monitor.direct:stable` | Full archive with the public key from signed direct builds |
| `install:sparkle:com.acerola.hagimi-monitor.direct:stable:legacy-no-key` | Archive visible to early builds, checked without borrowing the current key. This check grants no installation rights. |
| `changelog:com.acerola.hagimi-monitor.direct:stable` | GitHub release history for the direct build |

## 历史与实测

On 2026-12-14, verified the [official disk images](https://github.com/Acerola-1/hagimi-monitor/releases).
0.9.10 (1) uses `HagimiMonitor.app`. Versions 1.8.4 (109) and 1.8.5 (110) use `HagimiMonitorDirect.app`.
All three arm64 bundles passed strict code signing and Gatekeeper checks with Team `VTQ6S5M4K3`.
The SHA-256 of the 1.8.5 disk image matched GitHub’s published value,
`0c5a85b4198242e87a0414685667fbc8dfb221f867928aa771f6b780d7730e6d`.

`channel-verify --expect stable` reported 1.8.5 for all four historical fixtures.
The v0.1.0 result linked to the GitHub release page. Sparkle used the catalog feed for 0.9.3
and the embedded feed for 0.9.10 and 1.8.4. No unsigned app was launched.
For native Mac apps, `AppScanner` evaluates App Store receipts and TestFlight state.
The test passes both values of `isMASApp` for the same ID into the GitHub source.
The store build was checked against Apple metadata and upstream targets only. No live store receipt was tested.

## Changelog

The Sparkle feed supplied HTML for one version. The direct changelog follows stable GitHub tags.
The early, non-store ID uses the latest GitHub release notes.

```text
changelog pane  recipe changelog:com.acerola.hagimi-monitor.direct:stable: 40 entries; newest 1.8.5: 7 items, headings ["修复", "优化与体验", "Fixes", "Improvements", "What\'s Changed"]; first items ["修复等待蓝牙授权时可能卡住启动的问题。", "降低主面板展开时的内存峰值，减少菜单栏和收起态 CPU 明细的重复更新。", "缩短 CPU、GPU 进程排行的首次等待时间，加快菜单栏悬停摘要的显示。"]
```

## VM upgrades

On an Apple Silicon macOS 27.2 VM, the signed Release CLI updated 1.8.4 (109) and 0.9.10 (1)
to 1.8.5 (110). Each fixture ran once closed and once running. The closed app stayed closed,
and `duo check` changed from update available to up to date. After restoring the old build
and launching it, `duo restart` replaced the running process. Both new processes remained on
1.8.5 for the next ten seconds. All four installs created backups, changed the bundle inode,
downloaded 6,622,469 bytes and passed strict code signing and notarization checks.
No installer appeared in the app’s cache or support folders during either running test.

The 0.9.10 upgrade also crossed a major-version boundary. `duo install --yes` correctly
skipped it. Selecting that VM copy by path and confirming the single update and major-version
prompts allowed the upgrade in both runs. The original `HagimiMonitor.app` path was preserved.
