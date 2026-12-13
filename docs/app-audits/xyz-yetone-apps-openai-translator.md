# NextAI Translator

## Coverage

The [publisher](https://github.com/nextai-translator/nextai-translator) renamed OpenAI Translator to NextAI Translator. The early Apple Silicon universal DMG for 0.0.18 uses the same bundle ID with build `20230312.092842`. It had no Team ID and failed strict signature verification. Duo can check its short version, but the signature requirement means it needs a manual switch to a signed release. Versions 0.6.22, 0.6.83 and 0.6.84 shared a Team ID and each had matching short and build versions.

The [updater configuration](https://github.com/nextai-translator/nextai-translator/blob/main/src-tauri/tauri.conf.json) points to `latest.json` on GitHub Releases. The [release workflow](https://github.com/nextai-translator/nextai-translator/blob/main/.github/workflows/release.yaml) builds the aarch64 desktop app. Duo selects the standalone DMG, excluding browser extensions, the PopClip plugin and the Tauri self-update archive. On the older package, `feed-discover` found no Sparkle, Electron or MyGo source.

The 269 [GitHub releases](https://github.com/nextai-translator/nextai-translator/releases) examined included no Mac DMG marked as a prerelease. Direct installations of `xyz.yetone.apps.openai-translator` follow the stable track. A tag must consist of `v` followed by dot-separated numbers, so beta and RC suffixes are excluded. Copies with a store receipt or an owning package manager retain their existing source priority.

## Installation and nightly monitoring

- The public stable release is independent of per-device rollout. The selected arm64 installer, `NextAI.Translator_0.6.84_aarch64.dmg`, requires macOS 10.13 or later.
- Both 0.6.83 and 0.6.84 had matching short and build versions. Both passed strict signature and notarization checks for Team ID `LY7MVTUDZG`.
- The measured SHA-256 for 0.6.84 matched GitHub’s published digest, `273f2618bbca83fb301f2be3892b9001f33c6edaad70223bc7577b33a350b692`.
- Nightly monitoring enumerates `github:nextai-translator/nextai-translator:stable` for versions and `install:github:nextai-translator/nextai-translator:stable` for installers.
- Duo downloads the full DMG. The release provides no delta for this path. Duo does not reuse the app’s update cache.

## 历史与实测

### Changelog

On 2026-12-13, `channel-verify --expect stable` selected GitHub for `NextAI.Translator_0.6.83_aarch64.dmg` and offered 0.6.84. The release notes used a plain list with no separate headings.

```text
changelog pane  source structured: 1 entries; newest 0.6.84: 3 items, headings []; first items ["Desktop: a failed request now shows its ", "Desktop: request errors no longer includ", "Desktop: "Type the translation into the "]
```

## VM upgrade checks

On December 13–14, 2026, the signed Release CLI upgraded 0.6.83 to 0.6.84 in an Apple Silicon VM running macOS 27.2. With the app closed, `duo check` found an update and `duo install` left the app closed. A second check reported the current version.

After reinstalling and launching the older release, the running test upgraded it and replaced its process with `duo restart`. The new version was still present after ten seconds. Both runs backed up the previous copy and verified the new signature and notarization. NextAI Translator did not respond to a normal quit after the first background launch. Duo kept the process intact. The restart succeeded on a retest with the previous release launched in the foreground.

During the running test, the app’s cache and support directories contained no new installer larger than 8 MiB. Duo downloaded 21,878,139 bytes without reusing the Tauri update archive.
