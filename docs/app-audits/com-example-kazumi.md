# Kazumi

## Identity

- Bundle ID `com.example.kazumi`. Tested 2.4.9 (build 20409) and 2.5.0 (build 20500).
- The [official releases](https://github.com/Predidit/Kazumi/releases) provide a universal macOS DMG with arm64 and x86_64 slices. The current build requires macOS 12.0, below Duo’s minimum of macOS 15.
- Both copies have ad hoc signatures and no Team ID. The signing identifier matches the bundle ID.

## Coverage

The [release workflow](https://github.com/Predidit/Kazumi/blob/main/.github/workflows/release.yaml) builds a separate macOS package. The DMGs for 1.2.6, 1.4.7, 2.4.9 and 2.5.0 share a bundle ID and lack `SUFeedURL`. The samples showed no resident helper apps or separately installed services. All 147 release tags checked were stable, with numeric components. Searches by name in the official Homebrew casks and by bundle ID in the Chinese Mac App Store returned no matching entry. Copies with a store receipt or an owning package manager keep their usual source.

The [built-in updater](https://github.com/Predidit/Kazumi/blob/main/lib/services/update/auto_updater.dart) reads the version from a [project mirror](https://github.com/Predidit/Kazumi/blob/main/lib/request/config/api_endpoints.dart) and opens the downloaded DMG on macOS. The mirror and GitHub both pointed to 2.5.0 when checked.

## Detection and one-click installation

Duo compares the [latest stable GitHub tag](https://api.github.com/repos/Predidit/Kazumi/releases/latest) with the app’s short version and selects only `Kazumi_macos_<version>.dmg`. Everyone sees the same public version. In-place installation requires the user to enable updates verified by a published digest. Detection stays available with the setting off. Duo checks GitHub’s SHA-256, the bundle ID, version and signature seal. Copies signed by an identified developer keep their existing protections. The digest check does not establish notarization.

| Case | App behavior | Available evidence | Duo behavior |
| --- | --- | --- | --- |
| Delta updates | Opens the DMG | One full macOS installer | Downloads the full DMG |
| Cached installers | Downloads the installer itself | No verifiable local completion record | Downloads again and verifies the digest |

## Changelog

Duo reads the Markdown lists in the [release notes](https://github.com/Predidit/Kazumi/releases/tag/2.5.0) and filters for stable tags. The previous build produced this output.

`changelog pane  recipe changelog:com.example.kazumi:-: 40 entries; newest 2.5.0: 7 items, headings []; first items ["现在追番页优先显示个人评分 (#2928) (@mority398)", "现在 windows 便携版支持自动更新 (#2437 #2744 #2881)", "新增 brotli 与 zstd 压缩流支持 (@Predidit)"]`

## Nightly monitoring

The version, release notes and installer checks use `github:Predidit/Kazumi:stable`, `changelog:com.example.kazumi:-` and `install:github:Predidit/Kazumi:stable` respectively. The signed Release CLI passed both version and changelog checks with `duo verify --samples`. The full `duo verify-install --full` run verified the 56,409,985-byte DMG without skipping archive checks.

## 历史与实测

On 2026-12-13, the [previous release](https://github.com/Predidit/Kazumi/releases/tag/2.4.9) and [current build](https://github.com/Predidit/Kazumi/releases/download/2.5.0/Kazumi_macos_2.5.0.dmg) both passed strict signature verification. The SHA-256 measured for 2.5.0 matched GitHub’s published value, `c06432810558585bdaadd0c3e3c3cad4d290d3982a2870746a06f9caa5617a1c`.

In an Apple Silicon VM running macOS 27.2, GitHub answered for both versions. Duo offered 2.5.0 to 2.4.9 and reported 2.5.0 as current.

| Initial state | Versions and builds | Install time | Bytes downloaded | Inode | Result |
| --- | --- | --- | --- | --- | --- |
| Closed | 2.4.9 (20409) → 2.5.0 (20500) | 0m12.825s | 56,409,985 | 1138740 → 1139788 | Stayed closed. With digest updates disabled, Duo refused the write. |
| Running | 2.4.9 (20409) → 2.5.0 (20500) | 0m14.986s | 56,409,985 | 1140390 → 1141416 | Restarted with PID 16317 → 16399 |

The signed Release CLI replaced the app in place and returned `applied=true` in both runs. The backup list included the older copy. The running test reopened the app with `duo restart`. Both installs passed strict signature checks and reported the new version as current. Gatekeeper separately rejected the unnotarized builds. The test copies and backups were removed and the original setting restored.

## Reproduction

Run `channel-verify` on both DMGs. Copy the older app to an isolated macOS VM and run `duo check com.example.kazumi` with the signed Release CLI. Run `duo install com.example.kazumi --yes` once with the app closed and again from a running older copy. Verify the inode, short version, build and `codesign --verify --deep --strict`. Repeat the update check to confirm the result.
