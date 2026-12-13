# 每日法语听力

## 历史与实测

On 2026-12-14 an Apple Silicon macOS 27.2 VM verified the [vendor release](https://www.eudic.net/v4/fr/app/ting). The direct distribution has its own bundle ID, `com.eusoft.ting.fr`, separate from the English listening app and French dictionary. The universal app 26.11.2 (26.11.2.0) requires macOS 10.15. Strict signature and Gatekeeper checks passed with team `7L3ARZ2SN3`.

## Detection and installation

The bundled `app-update.yml` points to a [generic Electron feed](https://static.frdic.com/pkg/ting_fr/latest-mac.yml) on the default latest channel. Duo compares marketing versions. The manifest lists a ZIP and a DMG. The installer keeps the vendor's v parameter on the ZIP and verifies its SHA-512 digest and signature. No patch or separate Mac beta surfaced. Store copies remain managed by the store.

The bare manifest previously returned 26.9.1. The ZIP with the old v parameter already contained 26.11.2. The alternate hostname and a 26.11.1 version parameter also yielded the current app. Both vendor hosts also returned the same ETag and 359,506,345-byte length for the 26.9.1 and 26.11.2 disk image URLs. The earlier manifest advertised a 318,187,057-byte disk image. The version query alone does not retrieve an older build.

## Historical installation

The [April 2023 capture of the vendor DMG](https://web.archive.org/web/20230409215357id_/https://static.frdic.com/pkg/ting_fr/ting_fr.dmg) preserved version 9.6.3 (9.6.3.115). The 177,155,454-byte disk image matched the archive digest and had SHA-256 `2281079b40bf2c4536905791a9496e5d53e69ec463e2c0cb8a1400ac4f9e1467`. The universal binary required macOS 10.10. Its identity, team and Electron feed matched the current release. The original app passed strict signature and Gatekeeper checks.

In the VM, `channel-verify` detected 26.11.2 from the installed 9.6.3 app. A noninteractive `duo install` with `--yes` correctly skipped the major upgrade and left the old copy untouched. The CLI requires a separate confirmation for a change that might cross a license boundary.

With 9.6.3 closed, I selected the exact app path and confirmed the installation and major-version prompts separately. Duo updated the app to 26.11.2 (26.11.2.0) in 33 seconds and kept a 9.6.3 backup. The replacement passed strict signature and Gatekeeper checks. It remained closed and a new check reported no further update.

With a fresh 9.6.3 copy running, I confirmed both prompts again. The installation took 52 seconds. The app restarted from PID 51842 to 52332. The replacement had the expected 26.11.2 version, signing team and notarization. The backup contained 9.6.3 and a fresh check confirmed the new app was current. In both rounds the installer reported 346,674,622 transferred bytes. The independently inspected archive size appears below.

## Changelog

An uncached request retrieves the same manifest used for version checks. The recipe reads the list from `releaseNotes`, preserves the recent updates or improvements heading, and uses `releaseDate` for the date. Version 26.11.2 lists nine changes and four recent updates. A fixture covers the earlier 26.9.1 section format.

## Nightly verification

The full archive check is `install:electron:com.eusoft.ting.fr:stable`. The separate changelog check is `changelog:com.eusoft.ting.fr:-`.

On the same VM, the signed Release CLI selected 26.11.2 and reported the current app as up to date. The notes pane showed all 13 items, with the last four under the recent updates heading. The changelog check passed. The 346,314,964-byte ZIP matched the SHA-512 from the vendor feed. Full installer verification confirmed the version, both architectures and the signing team without warnings.

## Reproduction

In an isolated Apple Silicon VM, use `channel-verify <app-path> --expect stable` on the vendor's Mac release. Compare the ZIP query parameter and the two release notes sections with the manifest. Run `duo verify --only com.eusoft.ting.fr --no-installed` and `duo verify-install --full --only com.eusoft.ting.fr` to check the public sources without relying on a locally installed app.

To reproduce the historical upgrade, install the archived 9.6.3 app in the VM. Run `duo install <app-path>` in a terminal and inspect both prompts before confirming. Use a fresh 9.6.3 copy for the running test, then check the version after `duo restart <app-path>`.
