# CAD 快速看图 (CADReader)

## Coverage and detection

The [vendor's Mac API](https://cad.everdrawing.com/update/version/info/cadmac) identifies the product as `CadMac`. The release number in `CADReaderMac_{version}.dmg` must equal the `version` in the same object. Duo compares four-part `CFBundleVersion` values, as the marketing version omits the last component. No separate public beta or OS track surfaced on the [vendor site](https://cad.everdrawing.com/). [Homebrew cadreader](https://formulae.brew.sh/cask/cadreader) manages its own copies.

## Installation

The direct distribution of `com.glodonyuntu.cadreadermac` is a universal DMG requiring macOS 10.13. The API's MD5 field is empty and no other digests or patches are listed. Duo downloads the full signed app, including its embedded `Contents/Helpers/CADReader-Editor.app`, and checks its identity and signature.

## Changelog

The `pageUrl` field contains HTML. Duo preserves the two headings for the current changes and recent changes. The latter is a recap in the same entry, with no separate date or release number.

## 历史与实测

On 2026-12-13 and 14 an Apple Silicon macOS 27.2 VM verified the [5.2.4 DMG](https://yuntu-f.kuaicad.com/app/CADReaderMac_5.2.4.16.dmg) (5.2.4.16) and the current 5.2.5 DMG (5.2.5.17). The apps passed strict signature and Gatekeeper checks with team `8W3V44ACRN`. No Sparkle, Electron or MyGo source answered before the vendor probe was added.

The signed Release CLI detected 5.2.5.17 from 5.2.4.16. The changelog pane showed five items under two headings, starting with PDF-to-CAD conversion. With the app closed, an in-place upgrade preserved the old copy as a backup, passed signature and notarization checks, and reported the new build as current.

With the old app running, Duo installed the new release and `duo restart` replaced PID 32641 with PID 32881. Strict signature, Gatekeeper, backup and post-update version checks passed again.

## Nightly verification

`vendor:com.glodonyuntu.cadreadermac:stable` and `changelog:com.glodonyuntu.cadreadermac:-` passed. Full installer verification checked the 106,823,349-byte DMG and matched the identity and signing team of the installed app.

## Reproduction

In an isolated Apple Silicon VM copy 5.2.4.16 to the Applications folder. Check `duo check com.glodonyuntu.cadreadermac --all --json` for a four-part target build. Run `duo install com.glodonyuntu.cadreadermac --yes --json`. If the app was running, restart it and confirm the PID changed. Recheck the version and inspect `duo backups --json`.
