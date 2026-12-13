# 腾讯新闻 (Tencent News)

## Coverage and detection

The [Tencent News](https://news.qq.com/) desktop app declares `https://h5.news.qq.com/qqnews-desk` in its Electron configuration. The default manifest at that root returned a web page. The client adds an architecture directory at runtime. Both [mac-arm64](https://h5.news.qq.com/qqnews-desk/mac-arm64/latest-mac.yml) and [mac-intel](https://h5.news.qq.com/qqnews-desk/mac-intel/latest-mac.yml) offer stable 2.4.60 ZIPs under `com.tencent.macNet` with a macOS 10.15 minimum. Duo uses the native arm64 release on supported Apple Silicon hosts and compares marketing versions.

The adjacent beta manifests returned web pages for both architectures. No separately distributed Mac beta surfaced. [Homebrew qqnews](https://formulae.brew.sh/cask/qqnews) manages its own copies.

## Installation

Each files entry names a versioned ZIP, its size and a SHA-512 digest in 128 hexadecimal digits. Installation requires a filename matching the declared version and arm64 architecture, with a digest that decodes to 64 bytes in the same entry. The URL stays in the vendor's mac-arm64 directory. Duo converts the digest to the Base64 form checked by the installer. A missing or malformed digest leaves only the version and website available. The feed offered no patch.

## Changelog

The stable manifest includes a publication date without release notes or a changelog URL. No public notes organized by Mac version surfaced on the vendor site.

## 历史与实测

On 2026-12-14 the arm64 ZIP metadata for 2.4.20, 2.4.30, 2.4.40, 2.4.50 and 2.4.60 showed the same app identifier, minimum OS and embedded Electron base. On an Apple Silicon macOS 27.2 VM the 112,322,370-byte 2.4.60 ZIP matched the published SHA-512. Its app passed strict signature and Gatekeeper checks with team `LK6GS2WSHW`. The original source chain obtained no Mac version from the root URL.

The archived 2.4.40 and 2.4.50 ZIPs matched their historical Homebrew SHA-256 digests. Both passed strict signature checks, but Gatekeeper returned “Unnotarized Developer ID” in this VM. I removed both samples without launching them and left the security policy unchanged.

The [2.4.30 ZIP](https://h5.news.qq.com/qqnews-desk/mac-arm64/qqnews_2.4.30_arm64_signed.zip) matched the [archived arm64 SHA-256](https://github.com/Homebrew/homebrew-cask/blob/3281e7d79c39cf0fa3589255735d877a7de14305/Casks/q/qqnews.rb). The app passed strict signature and Gatekeeper checks with the same team as 2.4.60. The signed Release CLI detected the new version and selected its native ZIP. The release notes pane was empty.

An initial install attempt returned only the CLI stream header. The old bundle stayed in place. I repeated the test with the exact app path. With 2.4.30 closed, Duo installed 2.4.60 and left the app closed. With 2.4.30 running, the app restarted from PID 45665 to 45820. In both cases the backup contained 2.4.30, the replacement passed signature and Gatekeeper checks, and a fresh check reported 2.4.60 as current.

The install command reported 112,324,540 bytes transferred in each round. The package size comes from the full archive inspection. In the running round, the app's own updater also downloaded a copy of the ZIP. It appeared after the installation began. That copy matched the same SHA-512 digest.

## Staged restart

In a third run I let the vendor finish downloading before requesting installation. Its `~/Library/Caches/tencentnews-updater/pending/update-info.json` contained `fileName`, a hexadecimal `sha512` and `isAdminRightsRequired` set to false. The matching 112,322,370-byte ZIP and the app under `~/Library/Caches/com.tencent.macNet.ShipIt/update.*/` both contained a notarized 2.4.60 app.

Duo skipped the second install because the vendor had staged 2.4.60. Running `duo restart` handed off to the vendor updater. The PID changed from 46668 to 47017 and all 12 one-second checks reported 2.4.60. The backup contained 2.4.30 and the installed app passed identity, strict signature and Gatekeeper checks. A subsequent network version check timed out. The two unstaged runs above had successful final network checks.

## Nightly verification

The vendor probe `vendor:com.tencent.macNet:stable` reported 2.4.60. Full installer verification checked the 112,322,370-byte ZIP and confirmed the application identity and team.

## Reproduction

Start with the notarized 2.4.30 arm64 ZIP in an isolated Apple Silicon VM. Run `channel-verify <app-path> --expect stable` and check the version, filename and architecture against the public manifest. Use `duo install <app-path> --yes --json` and confirm the backup and replacement. Repeat while the app is running. For the staged case, wait for the vendor's ZIP and ShipIt app before requesting an install. Verify the skip reason and use `duo restart <app-path>` to apply the vendor's staged build.
