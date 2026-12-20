# Compositor

## Update detection

The [direct release](https://github.com/robbietilton/compositor/releases) uses `com.wonderassembly.compositor` with the [stable feed](https://raw.githubusercontent.com/robbietilton/Compositor/main/appcast.xml). Older copies back to 1.0 (build 1) point at the author’s previous GitHub handle (`https://raw.githubusercontent.com/RobbieOnGithub/Compositor/main/appcast.xml`), which currently serves the identical appcast response. The appcast stores release notes inside a non-standard `<changes>` tag rather than `<description>`, so generic Sparkle shows no displayable release notes. Use the stable GitHub release history.

## 历史与实测

The Team ID `3E4X3B9Z9T` and EdDSA public key `KZvD724t8QpzTR4OGrHrsCWt538TJ/g/qrTZii+o214=` matched in samples back to 1.0 (build 1).

The previous release 1.9.5 (build 91) and current release 2.0 (build 92) share Team ID `3E4X3B9Z9T`, pass strict `codesign` and `spctl` Notarized Developer ID checks, support `arm64`, and declare `LSMinimumSystemVersion` `26.0` (1.0 declared `26.5`, `x86_64 arm64`).

`channel-verify` selected Sparkle on 1.0 (build 1, legacy `RobbieOnGithub` feed) and 1.9.5 (build 91, current `robbietilton` feed), reporting `UPDATE → 2.0` on both and `up to date` on 2.0 (build 92). Before adding the changelog recipe, generic Sparkle showed `0 chars inline, changelogURL <nil>`.

## One-click installation

The feed selects the [full archive](https://github.com/robbietilton/Compositor/releases/download/v2.0/Compositor.dmg) (`9,522,342` bytes, `0` deltas) with EdDSA signature verified against `KZvD724t8QpzTR4OGrHrsCWt538TJ/g/qrTZii+o214=`.

`duo verify-install --full` downloaded and verified the 9.5 MB DMG on both feeds (`com.wonderassembly.compositor / 3E4X3B9Z9T`, `ok 2`, `failed 0`). Live in-place replacement via `duo install` was not run against `/Applications` in this pass.

## Changelog

The changelog pane in `channel-verify` showed 39 entries from GitHub release history (covering both two-part `v2.0` and three-part `v1.9.5` tags while excluding non-matching prerelease tags), with 3 items for 2.0.

```text
changelog pane  recipe changelog:com.wonderassembly.compositor:stable: 39 entries; newest 2.0: 3 items, headings []; first items ["Retro Print adds halftone dots, grain, i", "Bloom / Glow now has a Threshold slider ", "Choose which filters appear in menus und"]
```

## Nightly monitoring

The stable archive checks are `install:sparkle:com.wonderassembly.compositor:stable` (current feed) and `install:sparkle:com.wonderassembly.compositor:stable:legacy-feed` (`RobbieOnGithub` feed from 1.0). The changelog check is `changelog:com.wonderassembly.compositor:stable`. `duo verify --only compositor` (`changelog ✓ 1`) and `duo verify-install --full --only compositor` (`ok 2`) passed on 2026-12-20.
