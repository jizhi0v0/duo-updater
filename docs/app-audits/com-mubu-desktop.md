# 幕布 (Mubu)

## Coverage and detection

The [download page](https://mubu.com/apps) offers separate Apple Silicon and Intel disk images. The [desktop API](https://api2.mubu.com/v3/api/desktop_client/latest_version) lists Windows and Mac versions together. Duo compares `data.mac` with the marketing version of direct installs of `com.mubu.desktop`. The build number is a 14-digit timestamp. No separate public Mac beta or OS-specific update track surfaced. [Homebrew mubu](https://formulae.brew.sh/cask/mubu) manages its own copies.

## Installation

On Apple Silicon the recipe uses the versioned `Mubu-{version}-arm64.dmg`. The same directory contains an Intel package without the arm64 suffix. The API lists no patches or checksums. Duo downloads the full disk image and checks the app identity and signing team. The current arm64 build requires macOS 10.15 or later.

## Changelog

The [official change log](https://mubu.com/doc/d5501245199) loads through JavaScript. The public sharing endpoint exposed the document title and metadata only. A direct request for the body returned error 17. Duo opens the page in the changelog pane. `ChangelogCoverage` records the lack of a stable, versioned Mac list.

## 历史与实测

On 2026-12-13 and 14 an Apple Silicon macOS 27.2 VM verified 6.0.0 (20260910115906), [6.2.0](https://assets.mubu.com/client/6.2.0/Mubu-6.2.0-arm64.dmg) (20261126170210) and 6.2.1 (20261211141652). All three arm64 apps passed strict signature and Gatekeeper checks with team `XNU94SRNHQ`. The generic Electron base changed from mubu.com to imubu.com by 6.2.0. Requests for latest, beta and alpha Mac manifests returned web pages.

The signed Release CLI found 6.2.1 through the vendor probe and upgraded 6.2.0 in place both closed and running. The closed app stayed closed. After `duo restart`, PID 31488 exited and PID 31713 remained active. Both runs confirmed replacement of the app directory, the previous-version backup, signature and notarization, and an up-to-date result.

## Nightly verification

`vendor:com.mubu.desktop:stable` and the documented gap `coverage:com.mubu.desktop` passed. Full installer verification checked the 164,704,236-byte DMG and matched the installed app's identity and team.

## Reproduction

Copy the official 6.2.0 app to the Applications folder in a disposable Apple Silicon VM. Run `duo check com.mubu.desktop --all --json` and `duo install com.mubu.desktop --yes --json`. For a running copy, restart and verify the new process and version. Check `duo backups --json` for the prior version.
