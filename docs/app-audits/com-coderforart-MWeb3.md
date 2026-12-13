# MWeb Pro

## Verification

The [Chinese download page](https://zh.mweb.im/download.html) offers MWeb Pro 4, MWeb 3 and older releases. The SHA-256 of the 4.8.6 (1479) DMG matches the [4.x version endpoint](https://www.mweb.im/update_v4.json). It requires macOS 10.13. The vendor also links to [4.6.5](https://cdn.mweb.im/MWebPro465.dmg) (1278) for old license conversions. That version declares the same feed and key as 4.8.6.

The vendor's 3.4.4 (592) archive shares the `com.coderforart.MWeb3` identifier with Pro 4. Its Info.plist has no SUFeedURL. The vendor describes the license upgrade separately. Duo reads the installed copy's own Sparkle feed and does not assign the Pro 4 feed to 3.x by bundle ID. Store and [Homebrew mweb-pro](https://formulae.brew.sh/cask/mweb-pro) copies stay on their managed routes.

## Detection and installation

Version 4.8.6 declares the [stable Sparkle feed](https://cdn.mweb.im/sparkle/appcast.xml) and an EdDSA public key. The feed lists a signed ZIP and individually signed patches from builds 1436, 1418, 1398, 1386 and 1379. The website DMG provides the initial install. Sparkle selects the update archive.

## Changelog

The feed lists 47 releases back to 4.3.1. The 4.8.6 entry includes a publication date and notes in English, Simplified Chinese and Traditional Chinese. Duo uses Sparkle's inline notes and release history. The website groups 4.8.3 through 4.8.5 under one heading, while Sparkle has a separate entry for each build.

## VM verification

On 2026-12-14 an Apple Silicon macOS 27.2 VM checked the vendor's 3.4.4 and 4.8.6 disk images. Both apps passed strict signature and Gatekeeper checks with team `DVSKS64SK7`. The signed Release CLI reported no update source for 3.4.4. For 4.8.6, Sparkle reported the current version and five patches. Duo's release history contained 47 entries. The notes pane parsed 40 entries, including five items for 4.8.6.

The [4.8.5 disk image](https://cdn.mwebapp.cn/MWebPro485.dmg) contained build 1436. The app passed the same identity and signature checks. With the app closed, Duo transferred 1,107,990 bytes, matching the patch for build 1436. The installation changed the bundle to 4.8.6 (1479), created a backup of 4.8.5 and left the app closed. The installed app retained its x86_64 and arm64 slices, feed and signing team.

With 4.8.5 running, Duo used the same 1,107,990-byte patch. After installation the restart changed the PID from 45007 to 45094. Both rounds passed the backup, signature, notarization and final version checks.

## Nightly verification

`install:sparkle:com.coderforart.MWeb3:stable` uses the public Pro 4 feed and its bundled key to check the full ZIP. The full check measured 37,555,008 bytes and confirmed version 4.8.6 (1479), the bundle ID and team `DVSKS64SK7`. This entry only serves installer verification.

## Reproduction

On an isolated Apple Silicon Mac, use `channel-verify <app-path> --expect stable` on both 3.4.4 and 4.8.5. Only the latter should resolve the Pro 4 feed. With 4.8.5 installed, run `duo install com.coderforart.MWeb3 --yes --json`. Compare the reported bytes to the patch for build 1436. Check the version, backup and process after restart.
