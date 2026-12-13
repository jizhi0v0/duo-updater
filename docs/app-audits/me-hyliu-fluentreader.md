# Fluent Reader

## Installed copies

Bundle ID `me.hyliu.fluentreader`. The current [universal disk image](https://github.com/yang991178/fluent-reader/releases/download/v1.3.2/Fluent.Reader.1.3.2.dmg) requires macOS 13.0.0. Developer ID Team `P2CG8QD3BP` signed both images.

The [direct edition](https://github.com/yang991178/fluent-reader/blob/master/electron-builder.yml) and [store edition](https://github.com/yang991178/fluent-reader/blob/master/electron-builder-mas.yml) have distinct IDs. The [store record](https://apps.apple.com/app/id6761698838) uses `me.hyliu.fluent-reader-mas`. The [Homebrew cask](https://formulae.brew.sh/cask/fluent-reader) references the same GitHub DMG. Managed copies retain their package manager route.

The [0.2.0-alpha](https://github.com/yang991178/fluent-reader/releases/tag/v0.2.0-alpha) image used the same bundle ID, a plain 0.2.0 marketing version and an Intel-only executable without verified Developer ID signing. There is no current independent preview track. The recent Electron config names GitHub and lacks a standalone generic manifest. The [startup script](https://github.com/yang991178/fluent-reader/blob/master/src/main/update-scripts.ts) only records the installed version. Deferred installs therefore lead to the release page. The [build workflow](https://github.com/yang991178/fluent-reader/blob/master/.github/workflows/release-main.yml) generates the Unpacked ZIP for Windows. Select the universal DMG.

## Detection and installation

Read the [GitHub release](https://api.github.com/repos/yang991178/fluent-reader/releases/latest) and compare marketing versions. Rank eligible releases by version on list fallback. The installer checks the bundle ID, version and signing Team. Both direct images passed strict signature and Gatekeeper checks. The release page, image name and signed bundle must agree on the version. The changelog ranks only tags with a matching Mac image.

| Check | Client or publisher | Duo |
| --- | --- | --- |
| Delta updates | The client links to a full package or checks the publisher’s update service. No applicable Mac delta was observed. | Download the full DMG. |
| Staged packages | No completed package with reusable proof was found. | Download and verify a fresh copy. |

## Changelog

Parse the [published release notes](https://github.com/yang991178/fluent-reader/releases/tag/v1.3.2) as structured Markdown, filtering tags for the installed product and track.

`changelog pane  recipe changelog:me.hyliu.fluentreader:-: 14 entries; newest 1.3.2: 5 items, headings ["Features", "Fixed bugs"]; first items ["Allow resizing the article view for both", "Automatically load more articles when sc", "Slovak language support. #778"]`

## Nightly coverage

`github:yang991178/fluent-reader:stable`, `install:github:yang991178/fluent-reader:stable`, `changelog:me.hyliu.fluentreader:-`. Current DMG size is 228,694,669 bytes. The GitHub SHA-256 is `a5088738449c84c2e713ed36e00f6c032d3d15dba0fe4220fe0f560cd46af712`.

## 历史与实测

On 2026-12-14, compared [1.3.1](https://github.com/yang991178/fluent-reader/releases/tag/v1.3.1) (build 1.3.1) and [1.3.2](https://github.com/yang991178/fluent-reader/releases/tag/v1.3.2) (build 1.3.2) on Apple Silicon. The installer uses GitHub.

## Reproduction

In an isolated Apple Silicon macOS VM, run `channel-verify` on each official image. Copy the older release, check it with `duo check me.hyliu.fluentreader`, then run `duo install me.hyliu.fluentreader --yes` with the app closed and again from a fresh running copy. Check both version fields, the signature, the backup and the post-install status.
