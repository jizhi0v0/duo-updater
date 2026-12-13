# 每日法语听力

## 历史与实测

On 2026-12-14 an Apple Silicon macOS 27.2 VM verified the [vendor release](https://www.eudic.net/v4/fr/app/ting). The direct distribution has its own bundle ID, `com.eusoft.ting.fr`, separate from the English listening app and French dictionary. The universal app 26.11.2 (26.11.2.0) requires macOS 10.15. Strict signature and Gatekeeper checks passed with team `7L3ARZ2SN3`.

## Detection and installation

The bundled `app-update.yml` points to a [generic Electron feed](https://static.frdic.com/pkg/ting_fr/latest-mac.yml) on the default latest channel. Duo compares marketing versions. The manifest lists a ZIP and a DMG. The installer keeps the vendor's v parameter on the ZIP and verifies its SHA-512 digest and signature. No patch or separate Mac beta surfaced. Store copies remain managed by the store.

The bare manifest previously returned 26.9.1. The ZIP with the old v parameter already contained 26.11.2. The alternate hostname and a 26.11.1 version parameter also yielded the current app. Both vendor hosts also returned the same ETag and 359,506,345-byte length for the 26.9.1 and 26.11.2 disk image URLs. The earlier manifest advertised a 318,187,057-byte disk image. Without an authentic older archive, closed and running in-place upgrades remain unverified.

## Changelog

An uncached request retrieves the same manifest used for version checks. The recipe reads the list from `releaseNotes`, preserves the recent updates or improvements heading, and uses `releaseDate` for the date. Version 26.11.2 lists nine changes and four recent updates. A fixture covers the earlier 26.9.1 section format.

## Nightly verification

The full archive check is `install:electron:com.eusoft.ting.fr:stable`. The separate changelog check is `changelog:com.eusoft.ting.fr:-`.

On the same VM, the signed Release CLI selected 26.11.2 and reported the current app as up to date. The notes pane showed all 13 items, with the last four under the recent updates heading. The changelog check passed. The 346,314,964-byte ZIP matched the SHA-512 from the vendor feed. Full installer verification confirmed the version, both architectures and the signing team without warnings.

## Reproduction

In an isolated Apple Silicon VM, use `channel-verify <app-path> --expect stable` on the vendor's Mac release. Compare the ZIP query parameter and the two release notes sections with the manifest. Run `duo verify --only com.eusoft.ting.fr --no-installed` and `duo verify-install --full --only com.eusoft.ting.fr` to check the public sources without relying on a locally installed app.
