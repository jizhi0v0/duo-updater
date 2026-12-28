# Noda

## Installed copies

The direct app uses `app.noda.mac`.

[Noda](https://github.com/woodti/noda) requires Apple Silicon and macOS 26 or later.
The 0.1.0, 0.1.6 and 0.1.7 packages all contain arm64 code with a minimum system version of 26.0.
The launch release used a Chinese name. All three have the same ID and Team.
Their short versions match their build numbers. Homebrew installations from `woodti/tap/noda`
stay with the package manager.

`feed-discover` found no Sparkle, Electron or MyGo source in 0.1.6. All eight GitHub releases
examined were stable. The rule accepts a numeric `v` tag and a matching arm64 Noda disk image.

## Installation and monitoring

The public release provides a complete DMG. This route uses neither patches nor an app-specific stash.
Nightly checks cover `github:woodti/noda:stable` and `install:github:woodti/noda:stable`.
The GitHub source provides the latest release notes.

## 历史与实测

Checked the [official releases](https://github.com/woodti/noda/releases) on 2026-12-13 and 2026-12-14.
Both 0.1.6 and 0.1.7 passed strict code signing and notarization checks with Team `T4M23V77V6`.
The [0.1.7 disk image](https://github.com/woodti/noda/releases/download/v0.1.7/Noda-0.1.7-arm64.dmg) matched
the published SHA-256 digest `7257f75f67f4ddcb3d776fb291814c519c9db6ea50f09ebd929b432e8a35f21f`.

## Changelog

On the original 0.1.6 DMG, `channel-verify --expect stable` selected 0.1.7.

```text
changelog pane  source structured: 1 entries; newest 0.1.7: 3 items, headings []; first items ["**Multi-language support (8 languages)**", "**Live language switching**: switch inst", "**Native macOS bundles & AI adaptation**"]
```

## VM upgrades

The signed Release CLI updated 0.1.6 → 0.1.7 in an Apple Silicon macOS 27.2 VM on 2026-12-14.
The closed copy stayed closed, and `duo check` changed from update available to up to date.
The second run began with the original release running. `duo restart` replaced the process.
The new version stayed running for ten seconds. Both installs changed the inode, saved a backup
and passed strict code signing and notarization checks. No new installer appeared in the
inspected cache or application support folders during the running test.
Each upgrade downloaded 3,860,120 bytes.

## 夜扫覆盖（2026-12-28）

0.2.4 的 arm64 应用新增 `https://woodui.com/noda/appcast.xml`，包内 Ed25519 公钥为 `y35yAT45nOPHTEkzdXLCeBbDmhIWHQLarFlMRaMUOVA=`。VM 核对 GitHub 与 Sparkle 的 DMG 具有相同 SHA-256 `7485ed0862475c8942191b7ec59c2afba351d956afaf6f18f0338672d5d71a3f`。应用严格验签和 Gatekeeper 均通过，标识仍为 `app.noda.mac`，Team 仍为 `T4M23V77V6`。保留旧版的 `install:github:woodti/noda:stable` 及首见信息，新增 `install:sparkle:app.noda.mac:stable`。

同日 VM 用 `verify-install --full` 复核两条 0.2.4 路线均通过，Sparkle 整包签名通过。
