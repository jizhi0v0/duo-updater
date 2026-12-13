# 新浪财经 for Mac

## Coverage and detection

The [desktop download page](https://finance.sina.com.cn/desktopapp/download/) offers Windows, Intel Mac and Apple Silicon builds. Direct Mac installs of `com.sina.stock.desktop` use the generic Electron base `https://wap.cj.sina.cn/sf_pc_version_control` and default to the stable channel. [Homebrew sina-finance](https://formulae.brew.sh/cask/sina-finance) manages its own copies. The adjacent beta manifest returned HTTP 404. No other public Mac channel surfaced.

## Installation

The [official manifest](https://wap.cj.sina.cn/sf_pc_version_control/latest-mac.yml) lists ZIPs and DMGs for x64 and arm64, each with a SHA-512 digest. Duo's Electron source selects the arm64 ZIP and checks its digest and code signature. The manifest offered no separate patch.

## Changelog

The manifest's `releaseNotes` contains two brief summaries. The desktop download page lists the detailed changes under headings. The recipe takes the version from `log-ver` and the sections and list items from the following `log-body`, excluding download cards and FAQs.

## 历史与实测

On 2026-12-13 an Apple Silicon macOS 27.2 VM verified the official arm64 DMG for 1.2.4. Its build matches its marketing version. The app requires macOS 11.0 and passed strict signature and Gatekeeper checks with team `T49JP9H5TT`. Feed discovery confirmed the stable manifest and the production Electron source reported the app as current. Before the new changelog recipe the pane displayed no release notes.

On 2026-12-14 the official [1.2.3 arm64 DMG](https://file.finance.sina.com.cn/sinafinancedesktop/install/sinafinancedesktop-1.2.3-arm64.dmg) passed signature and Gatekeeper checks with the same team. The signed Release CLI found 1.2.4 through the installed Electron feed. The changelog pane showed 16 items under Features and Improvements for 1.2.4.

Full verification downloaded the 115,854,848-byte ZIP listed in the manifest and confirmed the installed identity and team. With the old app closed, Duo installed 1.2.4, kept a backup of 1.2.3 and left the app closed. This install reported 115,976,058 bytes transferred. Transfer accounting can include data from retries, so the package size above comes from the inspected archive.

With 1.2.3 running, Duo replaced it with 1.2.4. The restart changed the PID from 38872 to 39585. The new app passed strict signature and Gatekeeper checks. The previous version appeared in the backup inventory and the final check reported the installed app as current.

## Nightly verification

Full verification of `electron:com.sina.stock.desktop:stable` matched version 1.2.4 and team `T49JP9H5TT`. After an initial network timeout, `changelog:com.sina.stock.desktop:-` passed on retry. Both upgrade rounds displayed all 16 items.

## Reproduction

In an isolated Apple Silicon VM, start with the 1.2.3 arm64 disk image linked above. Run `channel-verify <app-path> --expect stable`, verify the two groups in the changelog and confirm that `duo check com.sina.stock.desktop --json` selects the arm64 ZIP. Run `duo install com.sina.stock.desktop --yes --json` and verify the backup, restart and current release.
