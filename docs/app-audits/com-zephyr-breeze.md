# Breeze

## Installed copies

Bundle ID `com.zephyr.breeze`. The current [universal disk image](https://github.com/breeze-project-org/Breeze/releases/download/v3.1.3/Breeze-macOS-v3.1.3.dmg) requires macOS 12.0. The app has an ad hoc signature and no Team ID. Its signing identifier matches its bundle ID.

The official 2.12.7 package also used `com.zephyr.breeze`. None of the three declared a Sparkle URL. The Homebrew cask list and the Chinese Mac App Store lookup did not yield a separate desktop edition. Store receipts and package manager ownership keep their normal routes.

The [Mac client](https://github.com/breeze-project-org/Breeze/blob/v3.1.2/lib/service/update/check_update.dart) tries the [project endpoint](https://api.windy-78.site/breeze), a CDN, then GitHub. Both the project endpoint and GitHub returned v3.1.3. The Mac prompt opens the release page. Only Android exposes an install button. The deferred route therefore offers a link to GitHub for a running 3.x installation. The custom-issue-246 prerelease had only Android assets.

The [migration instructions](https://github.com/breeze-project-org/Breeze/releases/tag/v3.0.15) ask users to back up their data before moving from v2 to v3. The [migration](https://github.com/breeze-project-org/Breeze/blob/v3.1.3/lib/object_box/migration/migration_v1_to_v2.dart) clears download tasks. A bundle backup cannot restore those records. Duo rechecks the installed version before exchanging bundles. For a 2.x installation, both download buttons show the backup instruction in their tooltip. The CLI reports a manual route and refuses the installation with the same instruction.

Compare the marketing version because both the installed and offered bundles carry build 2226. Select the versioned Mac DMG only.

## Detection and installation

Read the [GitHub release](https://api.github.com/repos/breeze-project-org/Breeze/releases/latest) and compare marketing versions. Rank eligible releases by version on list fallback. The digest-only setting must be enabled. The installer verifies the GitHub asset SHA-256, bundle ID, version and strict signature. It refuses to replace an existing Developer ID signature with an ad hoc one. Gatekeeper independently rejects the unnotarized application.

| Check | Client or publisher | Duo |
| --- | --- | --- |
| Delta updates | The client links to a full package or checks the publisher’s update service. No applicable Mac delta was observed. | Download the full DMG. |
| Staged packages | No completed package with reusable proof was found. | Download and verify a fresh copy. |

## Changelog

Parse the [published release notes](https://github.com/breeze-project-org/Breeze/releases/tag/v3.1.3) as structured Markdown, filtering tags for the installed product and track.

`changelog pane  recipe changelog:com.zephyr.breeze:-: 39 entries; newest 3.1.3: 20 items, headings ["功能更新", "修复", "优化", "ui调整"]; first items ["漫画列表筛选面板新增固定「跳转页面」功能，支持直接输入页码跳转", "漫画下载支持批量选章与指定目标文件夹，下载任务页支持按漫画分组展示", "漫画封面新增本地收藏星标，可在外观设置中通过「封面收藏标记」开关控制显示"]`

## Nightly coverage

`github:breeze-project-org/Breeze:stable`, `install:github:breeze-project-org/Breeze:stable`, `changelog:com.zephyr.breeze:-`. Current DMG size is 58,320,894 bytes. The GitHub SHA-256 is `302b8847e66728a0864aee36e2ad52d112a8642369b6bb46fa4f241bf8bb0587`.

## 历史与实测

On 2026-12-14, compared [3.1.2](https://github.com/breeze-project-org/Breeze/releases/tag/v3.1.2) (build 2226) and [3.1.3](https://github.com/breeze-project-org/Breeze/releases/tag/v3.1.3) (build 2226) on Apple Silicon. The installer uses GitHub.

| Start | Version (build) | Install time | Download (bytes) | inode | Outcome |
| --- | --- | --- | --- | --- | --- |
| Closed | 3.1.2 (2226) → 3.1.3 (2226) | 0m10.253s | 58,320,894 | 1241976 → 1242542 | Stayed closed. Opt-out blocked replacement |
| Running | 3.1.2 (2226) → 3.1.3 (2226) | 0m12.434s | 58,320,894 | 1243254 → 1243879 | Restarted with PID 29221 → 29328 |

Both rounds detected the older release, backed it up, returned `applied=true`, passed strict signature checks and reported the new version as current. The running round used `duo restart`. Test applications and backups were removed. The VM also kept 2.12.7 unchanged and displayed the backup requirement. With running-app deferral enabled, 3.1.2 stayed running and linked to the 3.1.3 release.

## Reproduction

In an isolated Apple Silicon macOS VM, run `channel-verify` on each official image. Copy the older release, check it with `duo check com.zephyr.breeze`, then run `duo install com.zephyr.breeze --yes` with the app closed and again from a fresh running copy. Check both version fields, the signature, the backup and the post-install status.
