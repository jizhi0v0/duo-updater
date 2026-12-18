import Foundation
import Testing
@testable import DuoUpdaterCore

/// The three rules this route was opened for, against the asset names their
/// repositories actually published (every stable release with a digest, read
/// from the GitHub API 2026-10-02 — see `docs/app-audits/org-alacritty.md`),
/// and Lokii, added since (both releases, 2026-10-07 — `docs/app-audits/com-lokii-app.md`),
/// and disktree (its two newest releases, 2026-10-12 — `docs/app-audits/io-github-tobi-disktree.md`),
/// and Obelus (its two newest releases, 2026-10-19 — `docs/app-audits/io-github-obelus-editor-obelus.md`),
/// and Disktree NSH (0.1.7/0.1.8, 2026-11-15 — `docs/app-audits/com-huacnlee-disktree.md`).
@Suite struct DigestOnlyRecipeTests {

    private static let expected: [String: [[String]]] = [
        "ad.neko.mithka": [
            ["mithka-1.12.8-20261115-macos-x64.zip", "mithka-1.12.8-20261115-macos-arm64.zip",
             "mithka-1.12.8-20261115-windows-arm64.zip", "release-manifest.json"],
            ["mithka-1.10.3-20261103-macos-universal.zip"],
        ],
        "app.Flick.Flick": [
            ["Flick-macOS-arm64.dmg", "Flick-macOS-arm64.dmg.sha256",
             "Flick-macOS-x86_64.dmg", "Flick-Windows-x86_64.zip", "Flick-Linux-amd64.deb"],
        ],
        "app.openmouse.desktop": [
            ["latest.json", "OpenMouse.dmg", "OpenMouseDesktopSetup.exe"],
        ],
        "com.example.kazumi": [
            ["Kazumi_windows_2.5.0.zip", "Kazumi_macos_2.5.0-rc.1.dmg",
             "Kazumi_macos_2.5.0.dmg.sha256", "Kazumi_macos_2.5.0.dmg"],
        ],
        "com.example.oneanime": [
            ["oneAnime_linux_1.4.7.AppImage", "oneAnime_macos_1.4.7-rc.1.dmg",
             "oneAnime_macos_1.4.7.dmg.sha256", "oneAnime_macos_1.4.7.dmg"],
        ],
        "com.retty.app": [
            ["Retty-linux-x86_64.tar.gz", "Retty-macos-x86_64.tar.gz",
             "Retty-macos-arm64.tar.gz.sha256", "Retty-macos-arm64.tar.gz"],
        ],
        "com.asterlink.app": [
            ["asterlink-2.6.0+260-macos-arm64-test.zip", "asterlink-2.6.0+260-macos-x64-test.dmg",
             "asterlink-2.6.0+260-macos-arm64.dmg", "asterlink-2.6.0+260-macos-arm64-test.dmg"],
        ],
        "com.zephyr.breeze": [
            ["Breeze-macOS-v3.1.3-beta.dmg", "Breeze-macOS-v3.1.3.dmg.sha256",
             "Breeze-macOS.dmg", "Breeze-macOS-v3.1.3.dmg"],
        ],
        "com.gstory.cinetry": [
            ["Cinetry_0.8.6+50_windows.zip", "Cinetry_0.8.6+50_macos.dmg.sha256",
             "Cinetry_0.8.5.2+49_macos.dmg", "Cinetry_0.8.6-beta+50_macos.dmg", "Cinetry_0.8.6+50_macos.dmg"],
        ],
        "fun.upup.musicfree": [
            ["MusicFree-1.0.1-darwin-x64.dmg", "MusicFree-1.0.1-darwin-x64-legacy.dmg",
             "MusicFree-1.0.0-beta.4-darwin-arm64.dmg", "MusicFree-1.0.1-darwin-arm64.dmg"],
        ],
        "org.alacritty": [
            ["Alacritty-v0.17.0.dmg", "Alacritty-v0.17.0-rc2.dmg"],
            ["Alacritty-v0.16.1.dmg", "alacritty.1.gz", "Alacritty-v0.16.1-portable.exe"],
        ],
        "org.flameshot.Flameshot": [
            ["Flameshot-14.0-macos-arm64.dmg", "Flameshot-14.0-macos-arm64.dmg.sha256sum",
             "Flameshot-14.0-macos-intel.dmg", "Flameshot-14.0-macos-intel.dmg.sha256sum",
             "flameshot-14.0.0-win64.zip"],
            ["Flameshot-13.3.0-artifact-macos-arm64.dmg", "Flameshot-13.3.0-artifact-macos-intel.dmg"],
        ],
        "org.darktable": [
            ["darktable-5.6.1-arm64.dmg", "darktable-5.6.1-x86_64.dmg", "darktable-5.6.1.tar.xz"],
            ["darktable-5.2.1-arm64-13.5.dmg", "darktable-5.2.1-arm64.dmg", "darktable-5.2.1-x86_64.dmg"],
            ["darktable-5.4.0-arm64.dmg"],
        ],
        "com.lokii.app": [
            ["Lokii-arm64.dmg", "Lokii-x86_64.dmg"],
            ["Lokii-arm64.dmg", "Lokii-x86_64.dmg"],
        ],
        "com.huacnlee.disktree": [
            ["disktree-v0.1.8-aarch64-apple-darwin-updater.tar.gz",
             "disktree-v0.1.8-aarch64-apple-darwin.tar.gz",
             "disktree-v0.1.8-x86_64-apple-darwin-updater.tar.gz",
             "disktree-v0.1.8-x86_64-apple-darwin.tar.gz",
             "disktree-v0.1.8-x86_64-unknown-linux-gnu-updater.tar.gz",
             "disktree-v0.1.8-x86_64-unknown-linux-gnu.tar.gz", "latest.json", "SHA256SUMS"],
            ["disktree-v0.1.7-aarch64-apple-darwin-updater.tar.gz",
             "disktree-v0.1.7-aarch64-apple-darwin.tar.gz",
             "disktree-v0.1.7-x86_64-unknown-linux-gnu-updater.tar.gz",
             "disktree-v0.1.7-x86_64-unknown-linux-gnu.tar.gz", "latest.json", "SHA256SUMS"],
        ],
        "io.github.tobi.disktree": [
            ["disktree-0.11.0-aarch64-linux.tar.gz", "disktree-0.11.0-aarch64-linux.tar.gz.sha256",
             "disktree-0.11.0-aarch64-macos.zip", "disktree-0.11.0-aarch64-macos.zip.sha256",
             "disktree-0.11.0-aarch64-windows.zip", "disktree-0.11.0-aarch64-windows.zip.sha256",
             "disktree-0.11.0-x86_64-linux.tar.gz", "disktree-0.11.0-x86_64-linux.tar.gz.sha256",
             "disktree-0.11.0-x86_64-macos.zip", "disktree-0.11.0-x86_64-macos.zip.sha256",
             "disktree-0.11.0-x86_64-windows.zip", "disktree-0.11.0-x86_64-windows.zip.sha256"],
            ["disktree-0.10.1-aarch64-linux.tar.gz", "disktree-0.10.1-aarch64-linux.tar.gz.sha256",
             "disktree-0.10.1-aarch64-macos.zip", "disktree-0.10.1-aarch64-macos.zip.sha256",
             "disktree-0.10.1-aarch64-windows.zip", "disktree-0.10.1-aarch64-windows.zip.sha256",
             "disktree-0.10.1-x86_64-linux.tar.gz", "disktree-0.10.1-x86_64-linux.tar.gz.sha256",
             "disktree-0.10.1-x86_64-macos.zip", "disktree-0.10.1-x86_64-macos.zip.sha256",
             "disktree-0.10.1-x86_64-windows.zip", "disktree-0.10.1-x86_64-windows.zip.sha256"],
        ],
        "io.github.obelus-editor.obelus": [
            ["ob-0.16.0-aarch64-pc-windows-msvc.zip", "ob-0.16.0-aarch64-unknown-linux-gnu.tar.xz",
             "ob-0.16.0-aarch64-unknown-linux-musl.tar.xz", "ob-0.16.0-universal2-apple-darwin.tar.xz",
             "ob-0.16.0-x86_64-pc-windows-msvc.zip", "ob-0.16.0-x86_64-unknown-linux-gnu.tar.xz",
             "ob-0.16.0-x86_64-unknown-linux-musl.tar.xz", "obelus-0.16.0-1.aarch64.rpm",
             "obelus-0.16.0-1.x86_64.rpm", "Obelus-0.16.0-aarch64-pc-windows-msvc.msi",
             "Obelus-0.16.0-universal2-apple-darwin.app.zip", "Obelus-0.16.0-x86_64-pc-windows-msvc.msi",
             "obelus-gui-0.16.0-1.aarch64.rpm", "obelus-gui-0.16.0-1.x86_64.rpm", "obelus-gui_0.16.0-1_amd64.deb",
             "obelus-gui_0.16.0-1_arm64.deb", "obelus-terminal.desktop", "obelus.desktop", "obelus.svg",
             "obelus.toml.tpl", "obelus_0.16.0-1_amd64.deb", "obelus_0.16.0-1_arm64.deb",
             "obg-0.16.0-aarch64-pc-windows-msvc.zip", "obg-0.16.0-aarch64-unknown-linux-gnu.tar.xz",
             "obg-0.16.0-aarch64.AppImage", "obg-0.16.0-universal2-apple-darwin.tar.xz",
             "obg-0.16.0-x86_64-pc-windows-msvc.zip", "obg-0.16.0-x86_64-unknown-linux-gnu.tar.xz",
             "obg-0.16.0-x86_64.AppImage", "SHA256SUMS"],
            ["ob-0.15.0-aarch64-pc-windows-msvc.zip", "ob-0.15.0-aarch64-unknown-linux-gnu.tar.xz",
             "ob-0.15.0-aarch64-unknown-linux-musl.tar.xz", "ob-0.15.0-universal2-apple-darwin.tar.xz",
             "ob-0.15.0-x86_64-pc-windows-msvc.zip", "ob-0.15.0-x86_64-unknown-linux-gnu.tar.xz",
             "ob-0.15.0-x86_64-unknown-linux-musl.tar.xz", "obelus-0.15.0-1.aarch64.rpm",
             "obelus-0.15.0-1.x86_64.rpm", "Obelus-0.15.0-aarch64-pc-windows-msvc.msi",
             "Obelus-0.15.0-universal2-apple-darwin.app.zip", "Obelus-0.15.0-x86_64-pc-windows-msvc.msi",
             "obelus-gui-0.15.0-1.aarch64.rpm", "obelus-gui-0.15.0-1.x86_64.rpm", "obelus-gui_0.15.0-1_amd64.deb",
             "obelus-gui_0.15.0-1_arm64.deb", "obelus-terminal.desktop", "obelus.desktop", "obelus.svg",
             "obelus.toml.tpl", "obelus_0.15.0-1_amd64.deb", "obelus_0.15.0-1_arm64.deb",
             "obg-0.15.0-aarch64-pc-windows-msvc.zip", "obg-0.15.0-aarch64-unknown-linux-gnu.tar.xz",
             "obg-0.15.0-aarch64.AppImage", "obg-0.15.0-universal2-apple-darwin.tar.xz",
             "obg-0.15.0-x86_64-pc-windows-msvc.zip", "obg-0.15.0-x86_64-unknown-linux-gnu.tar.xz",
             "obg-0.15.0-x86_64.AppImage", "SHA256SUMS"],
        ],
        "xyz.nextalone.nagram.desktop": [
            ["Nagram-7.4.6.1-macos.zip"],
        ],
    ]

    private func rule(_ bundleID: String) -> GitHubReleaseRule? {
        GitHubReleaseRegistry.rules.first { $0.bundleID == bundleID && $0.channel == .stable }
    }

    /// Presence anchor, and the shape every digest-only rule must have: an asset
    /// pattern, a format the bundle gates can read, and an audited channel.
    @Test func everyDigestOnlyRuleUsesABundleArchiveOnAnAuditedChannel() throws {
        let digestOnly = GitHubReleaseRegistry.rules.filter { $0.installTrust == .publishedDigestOnly }
        let stable = digestOnly.filter { $0.channel == .stable }
        #expect(Set(stable.map(\.bundleID)) == Set(Self.expected.keys))
        #expect(stable.allSatisfy { !$0.usePrereleases })

        let additionalChannels = digestOnly.filter { $0.channel != .stable }
        #expect(Set(additionalChannels.map { ChannelProofKey($0.bundleID, $0.channel) }) == [
            ChannelProofKey("xyz.nextalone.nagram.desktop", .beta),
            ChannelProofKey("com.microsoft.freehand", .preview),
        ])
        #expect(additionalChannels.allSatisfy { $0.usePrereleases })

        for rule in digestOnly {
            #expect(rule.installAssetPattern != nil, "\(rule.bundleID)")
            #expect(rule.installerKind != nil && rule.installerKind != .pkg, "\(rule.bundleID)")
        }
    }

    /// Exactly one arm64-runnable dmg per release, and never a checksum file,
    /// a prerelease's, or an OS-specific extra.
    @Test func eachPatternPicksTheOneDmgForThisMac() throws {
        let picks: [String: [String]] = [
            "ad.neko.mithka": ["mithka-1.12.8-20261115-macos-arm64.zip",
                               "mithka-1.10.3-20261103-macos-universal.zip"],
            "app.Flick.Flick": ["Flick-macOS-arm64.dmg"],
            "app.openmouse.desktop": ["OpenMouse.dmg"],
            "com.example.kazumi": ["Kazumi_macos_2.5.0.dmg"],
            "com.example.oneanime": ["oneAnime_macos_1.4.7.dmg"],
            "com.retty.app": ["Retty-macos-arm64.tar.gz"],
            "com.asterlink.app": ["asterlink-2.6.0+260-macos-arm64-test.dmg"],
            "com.zephyr.breeze": ["Breeze-macOS-v3.1.3.dmg"],
            "com.gstory.cinetry": ["Cinetry_0.8.6+50_macos.dmg"],
            "fun.upup.musicfree": ["MusicFree-1.0.1-darwin-arm64.dmg"],
            "org.alacritty": ["Alacritty-v0.17.0.dmg", "Alacritty-v0.16.1.dmg"],
            "org.flameshot.Flameshot": ["Flameshot-14.0-macos-arm64.dmg", "Flameshot-13.3.0-artifact-macos-arm64.dmg"],
            "org.darktable": ["darktable-5.6.1-arm64.dmg", "darktable-5.2.1-arm64.dmg", "darktable-5.4.0-arm64.dmg"],
            "com.lokii.app": ["Lokii-arm64.dmg", "Lokii-arm64.dmg"],
            "com.huacnlee.disktree": ["disktree-v0.1.8-aarch64-apple-darwin.tar.gz",
                                      "disktree-v0.1.7-aarch64-apple-darwin.tar.gz"],
            "io.github.tobi.disktree": ["disktree-0.11.0-aarch64-macos.zip", "disktree-0.10.1-aarch64-macos.zip"],
            "io.github.obelus-editor.obelus": ["Obelus-0.16.0-universal2-apple-darwin.app.zip",
                                               "Obelus-0.15.0-universal2-apple-darwin.app.zip"],
            "xyz.nextalone.nagram.desktop": ["Nagram-7.4.6.1-macos.zip"],
        ]
        for (bundleID, releases) in Self.expected {
            let pattern = try #require(rule(bundleID)?.installAssetPattern, "\(bundleID)")
            for (index, names) in releases.enumerated() {
                let assets = names.map { (name: $0, url: URL(string: "https://github.com/x/y/\($0)")!, size: Int64?.none) }
                let picked = GitHubReleaseRule.installableAsset(
                    from: assets, matching: pattern, preferring: .arm64, allowingIntelTranslation: false)
                #expect(picked?.url.lastPathComponent == picks[bundleID]?[index], "\(bundleID) release \(index)")
                // The rc asset ships under a prerelease tag, which `/releases/latest`
                // never returns; the pattern must still not prefer it. `-rc`, not
                // `rc`: disktree's `aarch64` spells it too.
                #expect(!(picked?.url.lastPathComponent.contains("-rc") ?? false))
            }
        }
    }
}
