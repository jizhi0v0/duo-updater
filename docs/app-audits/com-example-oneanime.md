# oneAnime

## Identity

- Bundle ID `com.example.oneanime`. Tested 1.4.6 (build 10406) and 1.4.7 (build 10407).
- The [official releases](https://github.com/Predidit/oneAnime/releases) provide a universal macOS DMG with arm64 and x86_64 slices. The current build requires macOS 12.0, below Duo’s minimum of macOS 15.
- Both copies have ad hoc signatures and no Team ID. The signing identifier matches the bundle ID.

## Coverage

The [release workflow](https://github.com/Predidit/oneAnime/blob/main/.github/workflows/release.yaml) builds a separate macOS package. The DMGs for 1.2.5, 1.4.6 and 1.4.7 share a bundle ID and lack `SUFeedURL`. The samples showed no resident helper apps or separately installed services. All 47 release tags checked were stable, with numeric components. Searches by name in the official Homebrew casks and by bundle ID in the Chinese Mac App Store returned no matching entry. Copies with a store receipt or an owning package manager keep their usual source.

The [version check](https://github.com/Predidit/oneAnime/blob/main/lib/utils/utils.dart) queries GitHub’s [latest release endpoint](https://github.com/Predidit/oneAnime/blob/main/lib/request/api.dart). When an update is available, the [app](https://github.com/Predidit/oneAnime/blob/main/lib/pages/my/my_controller.dart) offers a link to the GitHub release page.

## Detection and one-click installation

Duo compares the [latest stable GitHub tag](https://api.github.com/repos/Predidit/oneAnime/releases/latest) with the app’s short version and selects only `oneAnime_macos_<version>.dmg`. Everyone sees the same public version. In-place installation requires the user to enable updates verified by a published digest. Detection stays available with the setting off. Duo checks GitHub’s SHA-256, the bundle ID, version and signature seal. Copies signed by an identified developer keep their existing protections. The digest check does not establish notarization.

| Case | App behavior | Available evidence | Duo behavior |
| --- | --- | --- | --- |
| Delta updates | Opens the release page | One full macOS installer | Downloads the full DMG |
| Cached installers | Delegates downloads to the browser | No verifiable local completion record | Downloads again and verifies the digest |

## Changelog

Duo reads the Markdown lists in the [release notes](https://github.com/Predidit/oneAnime/releases/tag/1.4.7) and filters for stable tags. The previous build produced this output.

`changelog pane  recipe changelog:com.example.oneanime:-: 40 entries; newest 1.4.7: 4 items, headings []; first items ["适配 flutter 3.47", "修复番剧列表无法显示的问题", "修复特定情况下全屏无法退出的问题"]`

## Nightly monitoring

The version, release notes and installer checks use `github:Predidit/oneAnime:stable`, `changelog:com.example.oneanime:-` and `install:github:Predidit/oneAnime:stable` respectively. The signed Release CLI passed both version and changelog checks with `duo verify --samples`. The full `duo verify-install --full` run verified the 52,415,356-byte DMG without skipping archive checks.

## 历史与实测

On 2026-12-13, the [previous release](https://github.com/Predidit/oneAnime/releases/tag/1.4.6) and [current build](https://github.com/Predidit/oneAnime/releases/download/1.4.7/oneAnime_macos_1.4.7.dmg) both passed strict signature verification. The SHA-256 measured for 1.4.7 matched GitHub’s published value, `7387c820f6bd97bd417c4502efe2d39503a2728e29ebf8e3a95176488a764705`.

In an Apple Silicon VM running macOS 27.2, GitHub answered for both versions. Duo offered 1.4.7 to 1.4.6 and reported 1.4.7 as current.

| Initial state | Versions and builds | Install time | Bytes downloaded | Inode | Result |
| --- | --- | --- | --- | --- | --- |
| Closed | 1.4.6 (10406) → 1.4.7 (10407) | 0m19.305s | 52,415,356 | 1143272 → 1144324 | Stayed closed. With digest updates disabled, Duo refused the write. |
| Running | 1.4.6 (10406) → 1.4.7 (10407) | 0m18.680s | 52,415,356 | 1145445 → 1146701 | Restarted with PID 16811 → 16982 |

The signed Release CLI replaced the app in place and returned `applied=true` in both runs. The backup list included the older copy. The running test reopened the app with `duo restart`. Both installs passed strict signature checks and reported the new version as current. Gatekeeper separately rejected the unnotarized builds. The test copies and backups were removed and the original setting restored.

## Reproduction

Run `channel-verify` on both DMGs. Copy the older app to an isolated macOS VM and run `duo check com.example.oneanime` with the signed Release CLI. Run `duo install com.example.oneanime --yes` once with the app closed and again from a running older copy. Verify the inode, short version, build and `codesign --verify --deep --strict`. Repeat the update check to confirm the result.
