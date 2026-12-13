# Cinetry

## Installed copies

Bundle ID `com.gstory.cinetry`. The current [universal disk image](https://github.com/gstory0404/Cinetry/releases/download/0.8.6/Cinetry_0.8.6%2B50_macos.dmg) requires macOS 12.0. The app has an ad hoc signature and no Team ID. Its signing identifier matches its bundle ID.

The official 0.0.4 package also used `com.gstory.cinetry`. None of the three declared a Sparkle URL. The Homebrew cask list and the Chinese Mac App Store lookup did not yield a separate desktop edition. Store receipts and package manager ownership keep their normal routes.

The [project](https://github.com/gstory0404/Cinetry) publishes stable releases on GitHub and previews on separate file shares. The [preview announcement](https://t.me/cinetry/89) and [published file list](https://www.123865.com/s/3tw0Td-AfOkh) identify `Cinetry_0.8.5.2+49_macos.dmg`. Download required sign-in or payment, and a second mirror timed out. Its bundle ID and signing identity remain unverified. The vendor also published four-part previews such as 0.7.5.9. If the bundle ID matches, classify a four-part marketing version as preview before selecting a source. The stable source, stable changelog and one-click route all exclude that track. On a local rescan, switching tracks drops the cached GitHub offer and its release notes. No publicly verifiable preview feed was available.

Stable tags use three numeric components. The DMG carries an additional build after the plus sign. [0.8.3](https://github.com/gstory0404/Cinetry/releases/tag/0.8.3) had no matching Mac DMG. When GitHub returns a list, choose the highest eligible version. Update checks arrived in [0.0.13](https://github.com/gstory0404/Cinetry/releases/tag/0.0.13) and the in-app Mac updater arrived in [0.7.7](https://github.com/gstory0404/Cinetry/releases/tag/0.7.7). Deferred older copies use the release page. Supported newer versions keep their native updater.

## Detection and installation

Read the [GitHub release](https://api.github.com/repos/gstory0404/Cinetry/releases/latest) and compare marketing versions. Rank eligible releases by version on list fallback. The digest-only setting must be enabled. The installer verifies the GitHub asset SHA-256, bundle ID, version and strict signature. It refuses to replace an existing Developer ID signature with an ad hoc one. Gatekeeper independently rejects the unnotarized application.

| Check | Client or publisher | Duo |
| --- | --- | --- |
| Delta updates | The client links to a full package or checks the publisher’s update service. No applicable Mac delta was observed. | Download the full DMG. |
| Staged packages | No completed package with reusable proof was found. | Download and verify a fresh copy. |

## Changelog

Parse the [published release notes](https://github.com/gstory0404/Cinetry/releases/tag/0.8.6) as structured Markdown, filtering tags for the installed product and track.

`changelog pane  recipe changelog:com.gstory.cinetry:-: 40 entries; newest 0.8.6: 7 items, headings []; first items ["新增播放中可直接切换内核，自动模式也会在播放失败时尝试其他兼容内核", "新增Subsonic 资源库支持浏览和播放歌单", "新增长按倍速支持单独设置"]`

## Nightly coverage

`github:gstory0404/Cinetry:stable`, `install:github:gstory0404/Cinetry:stable`, `changelog:com.gstory.cinetry:-`. Current DMG size is 71,309,511 bytes. The GitHub SHA-256 is `66fb47c95e20b4215f89110039784c033688ed00d45e6d024626e78ea622a8ce`.

## 历史与实测

On 2026-12-14, compared [0.8.5](https://github.com/gstory0404/Cinetry/releases/tag/0.8.5) (build 49) and [0.8.6](https://github.com/gstory0404/Cinetry/releases/tag/0.8.6) (build 50) on Apple Silicon. The installer uses GitHub.

| Start | Version (build) | Install time | Download (bytes) | inode | Outcome |
| --- | --- | --- | --- | --- | --- |
| Closed | 0.8.5 (49) → 0.8.6 (50) | 1m3.011s | 71,309,511 | 1244215 → 1245413 | Stayed closed. Opt-out blocked replacement |
| Running | 0.8.5 (49) → 0.8.6 (50) | 0m13.571s | 71,309,511 | 1246033 → 1247375 | Restarted with PID 29757 → 29980 |

Both rounds detected the older release, backed it up, returned `applied=true`, passed strict signature checks and reported the new version as current. The running round used `duo restart`. Test applications and backups were removed.

## Reproduction

In an isolated Apple Silicon macOS VM, run `channel-verify` on each official image. Copy the older release, check it with `duo check com.gstory.cinetry`, then run `duo install com.gstory.cinetry --yes` with the app closed and again from a fresh running copy. Check both version fields, the signature, the backup and the post-install status.
