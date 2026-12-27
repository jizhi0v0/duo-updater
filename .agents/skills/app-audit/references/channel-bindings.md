# Channel bindings & fail-closed contract

Read this reference when an app shares one bundle ID across multiple release
tracks (Pattern B or C) and needs a `ChannelBinding` resolver.

`DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/ChannelBinding.swift`
(`resolver(for:)`) is the source of truth. When you add a binding, add its row
to the table below.

## Fail-closed & safety contract

Every custom `ChannelBinding` resolver must satisfy these invariants:

1. **Distinguish absent from unreadable — fail closed.**
   - File or key **absent** → return the vendor's documented default (often `nil` /
     `.stable`).
   - File **unreadable, symlinked to a pipe/device, oversized, malformed,
     corrupted, or timed out** → **fail closed** (return an undetermined/nil
     channel or suppress offers so a non-stable copy is never silently offered a
     stable downgrade). Never silently coerce read/parse errors to `.stable`.
2. **Use non-blocking, bounded reads.**
   - Prefer `ChannelBinding.readSmallPreferenceFile(at:limit:)` (checks `lstat`,
     opens with `O_NONBLOCK`, verifies regular file + size cap) instead of
     unbounded `Data(contentsOf:)`.
   - When reading a SQLite database or large config, bound the query/statement
     workload and handle lock/read failures by failing closed.
   - Read already-loaded bundle markers synchronously (never route a bundle
     Info.plist marker through a blocking resolver that can time out).
3. **Match the app's exact preference coercion and scope.**
   - Check Cocoa Boolean coercion (`true`, `1`, `"1"`, `"YES"`).
   - Check system/deployment preferences (`/Library/Preferences/...`, forced
     feed values) when the vendor supports managed installs (Tunnelblick).
   - Check portable / side-by-side data directories and binary markers when the
     app supports portable mode or CI builds (Nagram Desktop Qt, Wox).
   - For Electron apps, `userData` (`~/Library/Application Support/<name>/`) can
     differ per edition (Cindy global `CindyGlobal/` vs CN `Cindy/`). Verify the
     directory the running edition actually writes to.
4. **Respect user-selected Homebrew-only routes.**
   - When an app is also managed by Homebrew and the user chose Homebrew-only,
     ensure channel/feed bindings do not override that preference.
5. **Confirm both states on a real bundle.**
   - Flip the toggle on and off in the real app and inspect the file both ways
     ("absent", `false`, and "key removed" can resolve differently).
   - Run `channel-verify` in both states and verify `detected channel` follows
     the toggle.

## Where existing bindings find the channel choice

About half of real-world bindings do **not** use CFPreferences — check all of
these shapes before asking the user:

| App (bundle id) | Where | Key → non-stable | Effect |
|---|---|---|---|
| DuoPaste `io.duopaste.daemon` | CFPrefs | `sparkleIncludePrereleases` true → beta | Sparkle channel tag |
| Fork `com.DanPristupov.Fork` | CFPrefs | `applicationUpdateChannel` Int, 1 = stable, else Develop | feed swap |
| Rex `com.superlogical.rex` | CFPrefs | `RexAppUpdateChannel` String, `preview` / `snapshot` | feed swap |
| Surge `com.nssurge.surge-mac` | `~/Library/Application Support/com.nssurge.surge-mac/KDDefaults.plist` | `IncludeBetaBuilds` true | feed swap |
| OrbStack `dev.kdrag0n.MacVirt` | CFPrefs | `updates_optinChannel` String (beta / canary) | selects VendorProbe recipe |
| TablePlus `com.tinyapp.TablePlus` | CFPrefs (lower-cased domain) | `ViewSetting.IsReceiveBetaBuild` true | header `X-Tiny-Beta-Update: true` |
| CleanShot `pl.maketheweb.cleanshotx` | CFPrefs | `activationKey` (entitlement, not a train) | licence-keyed feed |
| Tailscale `io.tailscale.ipn.macsys` | CFPrefs | `UnstableUpdatesEnabled` → unstable, `RCUpdatesEnabled` → rc | selects VendorProbe recipe |
| IINA `com.colliderli.iina` | CFPrefs | `receiveBetaUpdate` true | feed swap |
| Alfred `com.runningwithcrayons.Alfred` | `~/Library/Application Support/Alfred/Alfred.alfredpreferences/preferences/local/<hash>/update/prefs.plist` | `prereleases` true | selects VendorProbe recipe |
| BetterDisplay `pro.betterdisplay.BetterDisplay` | CFPrefs | `preReleaseChannel` → beta, `internalReleaseChannel` → unstable | custom Sparkle channel tags |
| CapCut `com.lemon.lvoverseas` | INI `~/Movies/CapCut/User Data/Config/{updateInfo,channel}` `[General]` (sandboxed, outside container) | `joinBeta` true/1; else `tea_channel` = `capcutpc_beta` | selects VendorProbe recipe |
| CotEditor `com.coteditor.CotEditor` | container plist `~/Library/Containers/com.coteditor.CotEditor/Data/Library/Preferences/com.coteditor.CotEditor.plist` (needs FDA) | `checksUpdatesForBeta` true | selects GitHubReleaseRule |
| Windscribe `com.windscribe.client` | `~/Library/Preferences/com.windscribe.Windscribe2.plist` (file name ≠ bundle id) | `engineSettings`: base64 + SimpleCrypt + QDataStream Int, 1 beta / 2 guinea pig | selects VendorProbe recipe |
| super.engineering `com.zarifpour.superconductor` | JSON `~/.super.engineering/settings.json` (legacy `~/.superconductor/settings.json`) | `update_channel` ("nightly" or absent = nightly) | selects VendorProbe recipe |
| Mac Mouse Fix `com.nuebling.mac-mouse-fix` | `~/Library/Application Support/com.nuebling.mac-mouse-fix/config.plist` | `General.checkForPrereleases` true | feed swap |
| Cua Driver `com.trycua.driver` | plain text `~/.cua-driver/release-channel` | file contents `"nightly"` | selects GitHubReleaseRule |
| DBX `com.dbx.app` | SQLite `dbx.db`, `app_state.editor_settings` | `updateChannel` chooses stable or beta. Missing defaults to stable, unreadable is undetermined. | Channel-specific manifest and embedded Tauri build |
| Cindy `com.xd.cindy` / `com.xd.cindycn` | JSON `~/Library/Application Support/{CindyGlobal,Cindy}/update-channel-settings.json` | `enableBeta` true; absent → `orgDefaultEnableBeta` | selects GitHubReleaseRule |
| OBS `com.obsproject.obs-studio` | INI `~/Library/Application Support/obs-studio/global.ini` `[General]` | `UpdateBranch` = `beta`; `stable` → stable tag; absent → nil | Sparkle channel tag |
| iTerm2 `com.googlecode.iterm2` | CFPrefs | `CheckTestRelease` true → bundle's `SUFeedURLForTesting` (nil on nightly) | feed swap from Info.plist (`bundleFeeds`) |
| MonitorControl `app.monitorcontrol.MonitorControl` | CFPrefs (no UI yet) | `isBetaChannel` true → beta; else nil | Sparkle channel tag |
| DockDoor `com.ethanbills.DockDoor` | CFPrefs | `updateChannel` string `beta` → beta | Shared Sparkle appcast, untagged releases allowed in both modes |
| Transmission `org.m0k.transmission` | CFPrefs | `AutoUpdateBeta` true → beta | Shared appcast with prereleases identified by the vendor build version |
| SwiftVM `com.swiftvm.app` | bundle `SUFeedURL` (`bundleFeeds`) | `SUFeedURL` = `…/beta-channel/appcast-beta.xml` → beta; else nil | Sparkle channel tag |
| AdGuard `com.adguard.mac.adguard` | bundle Info.plist (`bundleStrings`) | `AGChannel` = `beta` / `nightly` / `release` | label only (each build declares its own feed) |
| VimR `com.qvacua.VimR` | CFPrefs nested dict under key `"168"` | `use-snapshot-update-channel` true → `.preview` | feed swap (both feeds from binding) |
| Ghostty, CodeEdit, Osaurus | constant (no preference) | — | fixed feed / fixed Sparkle tag |
