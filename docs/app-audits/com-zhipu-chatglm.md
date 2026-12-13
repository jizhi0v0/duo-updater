# ChatGLM (智谱清言)

## Coverage

The [official desktop client](https://chatglm.cn/) uses `com.zhipu.chatglm`. [Homebrew](https://formulae.brew.sh/cask/chatglm) provides the same universal DMG and retains control of its managed installs. The current Mac release requires macOS 12.0 or later. No separate tracks by macOS version, license or hardware were observed. The adjacent `beta-mac.yml` and `alpha-mac.yml` both returned 404.

## Detection and one-click installation

The embedded `app-update.yml` uses the generic provider. Its base URL ends in `windows`, a directory shared across platforms. The [stable Mac manifest](https://sfile.chatglm.cn/apk/xinyu/windows/latest-mac.yml) lists a universal ZIP and DMG with individual SHA-512 digests. Duo’s Electron source reads the public version, selects the ZIP and checks the corresponding digest and signing identity. The manifest supplied no separate delta package.

## Changelog

The public manifest supplied only a release date. No public history mapped to the Mac client’s versions was found.

`changelog pane  none — the pane says there are no release notes`

## Package and VM checks

On 2026-12-13, an Apple Silicon VM running macOS 27.2 verified the universal DMG for 2.0.9 (build 2.0.9) from Developer ID team `8A5X4JJ39T`. It passed deep strict signature and notarization checks. The `channel-verify --expect stable` result selected Electron and `chatglm_2.0.9_darwin_universal.zip`, reported the current version and displayed no release notes. The manifest had `stagingPercentage: 20`. Duo shows the public version without establishing that this machine qualifies for automatic delivery.

On 2026-12-14, the same VM tested in-place upgrades from [official 2.0.7](https://sfile.chatglm.cn/apk/xinyu/windows/chatglm_2.0.7_universal.dmg) to 2.0.9 with the app closed and running. Both releases shared the bundle ID, team and universal architecture. The closed test left the app closed. The initial running test failed to capture the PID by the Chinese process name. The repeat run used `NSRunningApplication` with the bundle ID and app path. The `duo restart` command replaced PID 20861 with 21045, and both executable paths were verified. No account was used and no conversations were started.

## Nightly monitoring

`AuditedUpdateFeeds` registers `electron:com.zhipu.chatglm:stable`. The command `duo verify-install --full --only com.zhipu.chatglm` exercises `install:electron:com.zhipu.chatglm:stable`.

The full VM check verified a 218,297,960-byte ZIP with the expected identity and team.

## Reproduction

On the old copy, `feed-discover` reports `electronVersionMismatch` because the manifest lists only the newest release. Verify the upgrade using the full detection and installation sequence.

Copy the stable app to `/Applications` in an isolated Apple Silicon VM. Check the manifest and download with `channel-verify <app-path> --expect stable`, then run `duo install com.zhipu.chatglm --yes --json`. For a running app, run `duo restart com.zhipu.chatglm` and confirm that the old process exits. Check the resulting version and backup with `duo check com.zhipu.chatglm --all --json` and `duo backups --json`.
