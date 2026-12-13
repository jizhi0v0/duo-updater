import Foundation
import DuoUpdaterCore

/// Public feed configurations established by the app-audit index, independent
/// of which applications happen to be installed on the nightly runner.
enum AuditedUpdateFeeds {
    enum Source: Sendable {
        case electron(ElectronUpdateConfig)
        case sparkle(feed: URL, publicKey: String?, channelNames: Set<String>)
    }

    struct Entry: Sendable {
        let name: String
        let bundleID: String
        /// The release-channel behavior to evaluate. `trackID` preserves a
        /// vendor's own label when it has no matching `ReleaseChannel` case.
        let channel: ReleaseChannel
        let trackID: String
        /// Separates observed feeds for the same bundle and track, such as
        /// Douchat's pre-migration and current public feed paths.
        let copyGroup: String?
        let source: Source
        /// Whether an observed payload's key represents this installed group.
        let usesRecordedSparkleKey: Bool
        /// A published key required to verify the appcast itself.
        let signedFeedPublicKey: String?
        /// Repo-relative source of the feed and track facts.
        let auditDocument: String

        var recipeID: String {
            let kind: String
            switch source {
            case .electron: kind = "electron"
            case .sparkle: kind = "sparkle"
            }
            let base = "\(kind):\(bundleID):\(trackID)"
            return copyGroup.map { "\(base):\($0)" } ?? base
        }

        /// A synthetic row for calling production sources without a machine's
        /// installed copy or preferences. Its path is deliberately nonexistent.
        var app: InstalledApp {
            let path = URL(fileURLWithPath:
                "/__duo_audited_feed_catalog__/\(recipeID).app")
            let sparkleFeed: URL?
            let electronUpdate: ElectronUpdateConfig?
            let publicKey: String?
            let channelNames: Set<String>
            let hasElectron: Bool
            switch source {
            case .electron(let config):
                sparkleFeed = nil
                electronUpdate = config
                publicKey = nil
                channelNames = []
                hasElectron = true
            case .sparkle(let feed, let key, let names):
                sparkleFeed = feed
                electronUpdate = nil
                publicKey = key
                channelNames = names
                hasElectron = false
            }
            return InstalledApp(
                name: name, bundleID: bundleID, shortVersion: "0", buildVersion: "0",
                path: path, isMASApp: false, sparkleFeedURL: sparkleFeed,
                electronUpdate: electronUpdate, sparkleChannelNames: channelNames,
                sparkleEdPublicKey: publicKey, hasSelfUpdater: hasElectron,
                hasSparkleUpdater: !hasElectron, releaseChannel: channel,
                channelIsAuthoritative: true)
        }
    }

    struct Gap: Sendable, Hashable {
        let bundleID: String
        let trackID: String
        let auditDocument: String
        let reason: String

        var id: String { "\(bundleID):\(trackID)" }
    }

    struct PublicKeyGap: Sendable, Hashable {
        let bundleID: String
        let auditDocument: String
        let reason: String
    }

    private static let adGuardAudit = "docs/app-audits/com-adguard-mac-adguard.md"
    private static let adGuardKey = "QJHVOSnToy0+O6rVFJ8wRrmsHVHY0M8y6OXPG6FmGkM="
    private static let rogueAmoebaAudit = "docs/app-audits/com-rogueamoeba-airfoil.md"
    private static let dockDoorFeed = "https://dockdoor.kepler.cafe/appcast.xml"
    private static let dockDoorPublicKey = "ANSWtGdda5j5Jgr53GvK7uE4KLaVs2cNFD8nKWXWrlI="
    private static let transmissionFeed = "https://update.transmissionbt.com/appcast.xml"
    private static let transmissionPublicKey = "7z50Cf3+j+rhWuwFKn6C5T+SEeZoqoQ3E02Xkj+cyN8="
    private static let transmissionAudit = "docs/app-audits/org-m0k-transmission.md"
    private static let scapplePublicKey = "fJxgXpvu34WTpz58HKEicfnPZdHnGLSX641pr+Jyp3g="
    private static let oneSwitchPublicKey = "z2lwSPpfFZuIZGl/+GHlMOyf7SmeKV0IbVvvs6rF4Xg="
    private static let rogueAmoebaStable: [(name: String, id: String)] = [
        ("Airfoil", "com.rogueamoeba.Airfoil"),
        ("Airfoil Satellite", "com.rogueamoeba.AirfoilSpeakers"),
        ("Farrago", "com.rogueamoeba.farrago"),
        ("Fission", "com.rogueamoeba.Fission"),
        ("Loopback", "com.rogueamoeba.Loopback"),
        ("Piezo", "com.rogueamoeba.Piezo"),
        ("SoundSource", "com.rogueamoeba.soundsource"),
    ]

    /// Current rows in `docs/app-audits/README.md`'s Electron-covered and
    /// Sparkle-covered sections, represented only where an exact public feed
    /// and track are established by that row's linked audit.
    static let entries: [Entry] = ([
        sparkle("Claude Duet", "com.anthropic.aibo.macOS", .stable,
                feed: "https://downloads.claude.ai/claude-duet/mac/appcast.xml",
                audit: "docs/app-audits/com-anthropic-aibo-macOS.md"),
        sparkle("Core Tunnel", "io.coressh.tunnel-direct", .stable,
                feed: "https://codinn.com/update/tunnel/appcast.xml",
                publicKey: "k4dEBJmVChz9idRSCWO0l07UmJ6niIDtFidijjWnYm8=",
                audit: "docs/app-audits/io-coressh-tunnel-direct.md"),
        sparkle("Itsycal", "com.mowglii.ItsycalApp", .stable,
                feed: "https://s3.amazonaws.com/itsycal/itsycal.xml",
                publicKey: "TxKIjUS10OYKgZaAQlRvDjFNEc28hG82wtRWlcNUYSc=",
                audit: "docs/app-audits/com-mowglii-ItsycalApp.md"),
        sparkle("Itsycal (legacy)", "com.mowglii.ItsycalApp", .stable,
                feed: "https://s3.amazonaws.com/itsycal/itsycal.xml",
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/com-mowglii-ItsycalApp.md"),
        sparkle("Medis", "li.zihua.medis2", .stable,
                feed: "https://api.getmedis.com/medis/sparkle",
                publicKey: "2qG4MHlynHsR8WWQhfRYIx1XZGSRhZyXkEurblPWV8I=",
                audit: "docs/app-audits/li-zihua-medis2.md"),
        sparkle("Medis (legacy)", "li.zihua.medis2", .stable,
                feed: "https://api.getmedis.com/medis/sparkle",
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/li-zihua-medis2.md"),
        sparkle("RewriteBar", "com.m91michel.rewritebar", .stable,
                feed: "https://rewritebar.com/app/appcast.xml",
                publicKey: "REHIQjLJi2GK1obzvcqPePres4epH+TQGzeVADYt8hE=",
                audit: "docs/app-audits/com-m91michel-rewritebar.md"),
        sparkle("OpenClip", "com.openclip.OpenClip", .stable,
                feed: "https://github.com/ganeshmshetty/openclip/releases/latest/download/appcast.xml",
                publicKey: "JbyKx5LUkYkM+ovsJ1NPDR2W+1ptfdsu6b51KBsKhWo=",
                audit: "docs/app-audits/com-openclip-OpenClip.md"),
        sparkle("Roost", "app.roostmail.mac", .stable,
                feed: "https://roostmail.app/appcast.xml",
                publicKey: "UWgx5FUCcjmUOX4fN5lG+VM8HIGTrWqll7fbZAS4TfE=",
                audit: "docs/app-audits/app-roostmail-mac.md"),
        sparkle("Crisp", "com.crisp.app", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.crisp.app")!.absoluteString,
                signedFeedPublicKey: "3UT7wZoXDzrAhwCMVS3DoPt2lcya9H/cvlyXliuPuhM=",
                audit: "docs/app-audits/com-crisp-app.md"),
        sparkle("Crisp (legacy)", "com.crisp.app", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.crisp.app")!.absoluteString,
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/com-crisp-app.md"),
        sparkle("SubEthaEdit", "de.codingmonkeys.SubEthaEdit.MacFULL", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "de.codingmonkeys.SubEthaEdit.MacFULL")!.absoluteString,
                audit: "docs/app-audits/de-codingmonkeys-SubEthaEdit-MacFULL.md"),
        sparkle("ProcessSpy", "com.itone.ProcessSpy", .stable,
                feed: "https://process-spy.app/archive/appcast.xml",
                publicKey: "vQcDqAHLjt7XG1/lsRHMsQ5342HBiz0XPYogO8GrwO0=",
                audit: "docs/app-audits/com-itone-ProcessSpy.md"),
        sparkle("ProcessSpy (Vercel)", "com.itone.ProcessSpy", .stable,
                feed: "https://process-spy.vercel.app/archive/appcast.xml",
                publicKey: "vQcDqAHLjt7XG1/lsRHMsQ5342HBiz0XPYogO8GrwO0=",
                copyGroup: "vercel",
                audit: "docs/app-audits/com-itone-ProcessSpy.md"),
        sparkle("Tungsten Edge", "com.caye.macosdockcc.v2", .stable,
                feed: "https://tungstenedge.app/appcast.xml",
                publicKey: "oOwdzOmmoDnopf5WceY+Ts8l3fEFK2zr3aFKc76uFuc=",
                audit: "docs/app-audits/com-caye-macosdockcc-v2.md"),
        sparkle("Sloth", "org.sveinbjorn.Sloth", .stable,
                feed: "https://sveinbjorn.org/files/appcasts/SlothAppcast.xml",
                publicKey: "XqfjBk0i1aF2FrZQfUIcpU+h7151345+3pSN9Bs7GwI=",
                audit: "docs/app-audits/org-sveinbjorn-Sloth.md"),
        sparkle("Sloth (legacy)", "org.sveinbjorn.Sloth", .stable,
                feed: "https://sveinbjorn.org/files/appcasts/SlothAppcast.xml",
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/org-sveinbjorn-Sloth.md"),
        sparkle("CodeRunner", "com.krill.CodeRunner", .stable,
                feed: "https://coderunnerapp.com/appcast.xml",
                publicKey: "bWzePeyQcp4b4GXSEZh1AoAyYHpmuM7BR7zt72JK/B8=",
                audit: "docs/app-audits/com-krill-CodeRunner.md"),
        sparkle("CodeRunner (legacy)", "com.krill.CodeRunner", .stable,
                feed: "https://coderunnerapp.com/appcast.xml",
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/com-krill-CodeRunner.md"),
        sparkle("Mole", "com.tw93.MoleApp", .stable,
                feed: "https://mole.fit/appcast.xml",
                publicKey: "lYuIag2+oNRAHSLDFzuGUJ5j3++51mWjDSSFN5751mA=",
                audit: "docs/app-audits/com-tw93-MoleApp.md"),
        sparkle("Hyperkey", "com.knollsoft.Hyperkey", .stable,
                feed: "https://hyperkey.app/downloads/updates.xml",
                publicKey: "lpt9M3PhocbZ3MZiLH+crEqRfU11kfoNzGxSqiEIdvM=",
                audit: "docs/app-audits/com-knollsoft-Hyperkey.md"),
        sparkle("Reminders MenuBar", "br.com.damascenorafael.reminders-menubar", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "br.com.damascenorafael.reminders-menubar")!.absoluteString,
                publicKey: "mlItEoQkNMuqmwMD76ZCJfJX/l24/P8YjsuLXBBLEds=",
                audit: "docs/app-audits/br-com-damascenorafael-reminders-menubar.md"),
        sparkle("Reminders MenuBar (legacy)", "br.com.damascenorafael.reminders-menubar", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "br.com.damascenorafael.reminders-menubar")!.absoluteString,
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/br-com-damascenorafael-reminders-menubar.md"),
        sparkle("MiaoYan", "com.tw93.miaoyan", .stable,
                feed: "https://miaoyan.app/appcast.xml",
                publicKey: "seQrPHFOWomxlN8ufdI3/ba1/HL1t86TkzRb53FSGys=",
                audit: "docs/app-audits/com-tw93-miaoyan.md"),
        sparkle("Petrichor", "org.Petrichor", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "org.Petrichor")!.absoluteString,
                publicKey: "YPobXg0pi8vxrnsOk3ApMu2QF46GSFW68vwXjzuNEz4=",
                audit: "docs/app-audits/org-Petrichor.md"),
        sparkle("Petrichor (legacy)", "org.Petrichor", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "org.Petrichor")!.absoluteString,
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/org-Petrichor.md"),
        sparkle("DevKnife", "com.solotuna.devknife", .stable,
                feed: "https://files.solotuna.com/devknife/appcast.xml",
                publicKey: "2tA1BOAjUAcZYd8sSsnuhqCEYRIgsrXWCQGaEG751Ik=",
                audit: "docs/app-audits/com-solotuna-devknife.md"),
        sparkle("DisplayBuddy", "com.sids.DisplayBuddy", .stable,
                feed: "https://displaybuddy.app/public/appcast.xml",
                publicKey: "N18mVKshhBt3LMUXBiSZYCe3dHZr3IU/MfWgYOYYya4=",
                audit: "docs/app-audits/com-sids-DisplayBuddy.md"),
        sparkle("Zipic", "studio.5km.zipic", .stable,
                feed: "https://releases.5km.tech/zipic/appcast.xml",
                publicKey: "U0mxe9F6FlB/zDEiNcDPTkNRIFlDLE+7s+4yGx+WxkE=",
                audit: "docs/app-audits/studio-5km-zipic.md"),
        sparkle("SideNotes", "com.apptorium.SideNotes-paddle", .stable,
                feed: "https://www.apptorium.com/updates/sidenotes",
                audit: "docs/app-audits/com-apptorium-SideNotes-paddle.md"),
        sparkle("Dropzone 4", "com.aptonic.Dropzone4", .stable,
                feed: "https://updates.aptonic.com/dz4/updates.xml",
                publicKey: "6MsU+4YugaAMxotdjNLr/fPZGpMCZperTFel/c2dwnU=",
                audit: "docs/app-audits/com-aptonic-Dropzone4.md"),
        sparkle("Dropzone 5", "com.aptonic.Dropzone5", .stable,
                feed: "https://updates.aptonic.com/dz5/updates.xml",
                publicKey: "6MsU+4YugaAMxotdjNLr/fPZGpMCZperTFel/c2dwnU=",
                audit: "docs/app-audits/com-aptonic-Dropzone4.md"),
        sparkle("Spokenly", "app.spokenly", .stable,
                feed: "https://spokenly.app/appcast.xml",
                publicKey: "DNwUpBjG8eHCiv1JA2iT+ko6LRl3xut6jQ8CmENJbEk=",
                audit: "docs/app-audits/app-spokenly.md"),
        sparkle("KeyCastr", "io.github.keycastr", .stable,
                feed: "https://keycastr.github.io/appcast.xml",
                publicKey: "Ddy5wePDO7kDtpd0s2Y8nGBgVR3HLs1p96Xvhg24/Vc=",
                audit: "docs/app-audits/io-github-keycastr.md"),
        sparkle("QLMarkdown", "org.sbarex.QLMarkdown", .stable,
                feed: "https://sbarex.github.io/QLMarkdown/appcast.xml",
                publicKey: "J+ikFQXeR6eaUV0jvyfZAJKeYh+9UKGJuD/kJSIXnZk=",
                audit: "docs/app-audits/org-sbarex-QLMarkdown.md"),
        sparkle("Syntax Highlight", "org.sbarex.SourceCodeSyntaxHighlight", .stable,
                feed: "https://sbarex.github.io/SourceCodeSyntaxHighlight/appcast.xml",
                publicKey: "J+ikFQXeR6eaUV0jvyfZAJKeYh+9UKGJuD/kJSIXnZk=",
                audit: "docs/app-audits/org-sbarex-SourceCodeSyntaxHighlight.md"),
        sparkle("Syntax Highlight (legacy)", "org.sbarex.SourceCodeSyntaxHighlight", .stable,
                feed: "https://sbarex.github.io/SourceCodeSyntaxHighlight/appcast.xml",
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/org-sbarex-SourceCodeSyntaxHighlight.md"),
        electron("Apifox", "cn.apifox.app", .stable,
                 url: "https://api.apifox.cn/api/v1/configs/client-updates/2.8.55/mac-arm64/",
                 channel: "latest", audit: "docs/app-audits/cn-apifox-app.md"),
        electron("Apifox Alpha", "cn.apifox.app", .alpha,
                 url: "https://api.apifox.cn/api/v1/configs/client-updates/2.8.57-alpha.1/mac-arm64/",
                 channel: "alpha", audit: "docs/app-audits/cn-apifox-app.md"),
        sparkle("FineTune", "com.finetuneapp.FineTune", .stable,
                feed: "https://raw.githubusercontent.com/ronitsingh10/FineTune/main/appcast.xml",
                publicKey: "xExSoQmCLDCez0KyhZ9EM9PdOZFZgyX/+VF+OVrpIlo=",
                audit: "docs/app-audits/com-finetuneapp-FineTune.md"),
        sparkle("FineTune (legacy without Sparkle)", "com.finetuneapp.FineTune", .stable,
                feed: "https://raw.githubusercontent.com/ronitsingh10/FineTune/main/appcast.xml",
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/com-finetuneapp-FineTune.md"),
        sparkle("Hammerspoon", "org.hammerspoon.Hammerspoon", .stable,
                feed: "https://raw.githubusercontent.com/Hammerspoon/hammerspoon/master/appcast.xml",
                audit: "docs/app-audits/org-hammerspoon-Hammerspoon.md"),
        sparkle("Pika", "com.superhighfives.Pika", .stable,
                feed: "https://superhighfives.com/releases/pika",
                publicKey: "+hHTCW8zfGxSQeowmFxlZzE4N/fxolLQRpA7zLlzBvk=",
                audit: "docs/app-audits/com-superhighfives-Pika.md"),
        sparkle("Pika Beta", "com.superhighfives.Pika", .beta,
                feed: "https://superhighfives.com/releases/pika/betas",
                publicKey: "+hHTCW8zfGxSQeowmFxlZzE4N/fxolLQRpA7zLlzBvk=",
                audit: "docs/app-audits/com-superhighfives-Pika.md"),
        sparkle("Input Source Pro", "com.runjuu.Input-Source-Pro", .stable,
                feed: "https://inputsource.pro/stable/appcast.xml",
                publicKey: "oVx6o5OjVhhAmgHLxajfyBWZL+aU0C27ncWAaDl1nXI=",
                audit: "docs/app-audits/com-runjuu-Input-Source-Pro.md"),
        sparkle("Input Source Pro Beta", "com.runjuu.Input-Source-Pro", .beta,
                feed: "https://inputsource.pro/beta/appcast.xml",
                publicKey: "oVx6o5OjVhhAmgHLxajfyBWZL+aU0C27ncWAaDl1nXI=",
                audit: "docs/app-audits/com-runjuu-Input-Source-Pro.md"),
        sparkle("Easydict", "com.izual.Easydict", .stable,
                feed: "https://raw.githubusercontent.com/tisfeng/Easydict/main/appcast.xml",
                publicKey: "9Ee1FtAsmJHFD79H4bToJhAOJmTtkTYIUDr23ofEWiU=",
                audit: "docs/app-audits/com-izual-Easydict.md"),
        sparkle("Easydict Beta", "com.izual.Easydict", .beta,
                feed: "https://raw.githubusercontent.com/tisfeng/Easydict/main/appcast.xml",
                channelNames: ["beta"], publicKey: "9Ee1FtAsmJHFD79H4bToJhAOJmTtkTYIUDr23ofEWiU=",
                audit: "docs/app-audits/com-izual-Easydict.md"),
        sparkle("Bob Community", "com.ripperhe.Bob", .stable,
                feed: "https://gitee.com/ripperhe/Bob/raw/master/appcast.xml",
                publicKey: "9A+xsrQOIlVVWM8Ck/XH0AoTCqHf7S7S1SKTNP62LJE=",
                audit: "docs/app-audits/com-ripperhe-Bob.md"),
        sparkle("印象笔记", "com.yinxiang.Mac", .stable,
                feed: "https://update.yinxiang.com/public/ENMacSMD/EvernoteMacUpdate.xml",
                audit: "docs/app-audits/com-yinxiang-mac.md"),
        sparkle("LinearMouse", "com.lujjjh.LinearMouse", .stable,
                feed: "https://linearmouse.app/appcast.xml",
                audit: "docs/app-audits/com-lujjjh-LinearMouse.md"),
        sparkle("LinearMouse Beta", "com.lujjjh.LinearMouse", .beta,
                feed: "https://linearmouse.app/appcast.xml", channelNames: ["beta"],
                audit: "docs/app-audits/com-lujjjh-LinearMouse.md"),
        sparkle("LinearMouse (legacy feed)", "com.lujjjh.LinearMouse", .stable,
                feed: "https://app.linearmouse.org/appcast.xml", copyGroup: "legacy-feed",
                audit: "docs/app-audits/com-lujjjh-LinearMouse.md"),
        sparkle("LinearMouse Beta (legacy feed)", "com.lujjjh.LinearMouse", .beta,
                feed: "https://app.linearmouse.org/appcast.xml", channelNames: ["beta"],
                copyGroup: "legacy-feed", audit: "docs/app-audits/com-lujjjh-LinearMouse.md"),
        sparkle("DockDoor", "com.ethanbills.DockDoor", .stable,
                feed: dockDoorFeed, publicKey: dockDoorPublicKey,
                audit: "docs/app-audits/com-ethanbills-DockDoor.md"),
        sparkle("DockDoor Beta", "com.ethanbills.DockDoor", .beta,
                feed: dockDoorFeed, channelNames: ["beta"], publicKey: dockDoorPublicKey,
                audit: "docs/app-audits/com-ethanbills-DockDoor.md"),
        sparkle("Transmission", "org.m0k.transmission", .stable,
                feed: transmissionFeed, publicKey: transmissionPublicKey, audit: transmissionAudit),
        sparkle("Transmission Beta", "org.m0k.transmission", .beta,
                feed: transmissionFeed, publicKey: transmissionPublicKey, audit: transmissionAudit),
        sparkle("Transmission (legacy DSA)", "org.m0k.transmission", .stable,
                feed: transmissionFeed, copyGroup: "legacy-dsa",
                usesRecordedSparkleKey: false, audit: transmissionAudit),
        sparkle("Transmission Beta (legacy DSA)", "org.m0k.transmission", .beta,
                feed: transmissionFeed, copyGroup: "legacy-dsa",
                usesRecordedSparkleKey: false, audit: transmissionAudit),
        sparkle("Transmission (legacy HTTP and DSA)", "org.m0k.transmission", .stable,
                feed: transmissionFeed, copyGroup: "legacy-http-dsa",
                usesRecordedSparkleKey: false, audit: transmissionAudit),
        sparkle("Transmission Beta (legacy HTTP and DSA)", "org.m0k.transmission", .beta,
                feed: transmissionFeed, copyGroup: "legacy-http-dsa",
                usesRecordedSparkleKey: false, audit: transmissionAudit),
        sparkle("Scapple", "com.literatureandlatte.scapple", .stable,
                feed: "https://www.literatureandlatte.com/updates/mac-scapple/scapple.xml",
                publicKey: scapplePublicKey,
                audit: "docs/app-audits/com-literatureandlatte-scapple.md"),
        sparkle("Scapple (legacy feed)", "com.literatureandlatte.scapple", .stable,
                feed: "https://www.literatureandlatte.com/downloads/scapple/scapple.xml",
                publicKey: scapplePublicKey, copyGroup: "legacy-feed",
                audit: "docs/app-audits/com-literatureandlatte-scapple.md"),
        sparkle("Scapple (legacy DSA)", "com.literatureandlatte.scapple", .stable,
                feed: "https://www.literatureandlatte.com/downloads/scapple/scapple.xml",
                copyGroup: "legacy-dsa", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/com-literatureandlatte-scapple.md"),
        sparkle("Transmit 5", "com.panic.Transmit", .stable,
                feed: SparkleFeedCatalog.replacement(
                    forBundleID: "com.panic.Transmit",
                    declaredFeed: URL(string: "https://www.panic.com/updates/update.php"),
                    installedVersion: "5.0")!.absoluteString,
                audit: "docs/app-audits/com-panic-Transmit.md"),
        sparkle("Acorn 8", "com.flyingmeat.Acorn8", .stable,
                feed: "https://flyingmeat.com/download/acorn8update.xml",
                audit: "docs/app-audits/com-flyingmeat-Acorn8.md"),
        sparkle("Acorn 8 Test Releases", "com.flyingmeat.Acorn8", .beta,
                feed: "https://flyingmeat.com/download/latest/acorn8update.xml",
                audit: "docs/app-audits/com-flyingmeat-Acorn8.md"),
        // The v6 and v26 packages share an ID but declare different appcasts.
        sparkle("Royal TSX v6", "com.lemonmojo.RoyalTSX.App", .stable,
                feed: "https://royaltsx-v6.royalapps.com/updates_stable",
                audit: "docs/app-audits/com-lemonmojo-RoyalTSX-App.md"),
        sparkle("Royal TSX v26 Beta", "com.lemonmojo.RoyalTSX.App", .beta,
                feed: "https://royaltsx-v26.royalapps.com/app/updates",
                channelNames: ["beta"], publicKey: "48ZqGC3v4p507RvAi3q5V02dh3GyoLF7VAuFqN1qTdA=",
                audit: "docs/app-audits/com-lemonmojo-RoyalTSX-App.md"),
        sparkle("Audio Hijack", "com.rogueamoeba.audiohijack", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.rogueamoeba.audiohijack")!.absoluteString,
                audit: "docs/app-audits/com-rogueamoeba-audiohijack.md"),
        sparkle("Thunder", "com.xunlei.Thunder", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.xunlei.Thunder")!.absoluteString,
                publicKey: "/NMXNRwowlSqn85Vr+BrjjRltxdy9GWWgyOHQjzkaTY=",
                audit: "docs/app-audits/com-xunlei-thunder.md"),
        sparkle("One Switch", "studio.fireball.OneSwitch", .stable,
                feed: "https://fireball.studio/api/release_manager/studio.fireball.OneSwitchOfficial.xml",
                publicKey: oneSwitchPublicKey,
                audit: "docs/app-audits/studio-fireball-OneSwitch.md"),
        sparkle("One Switch Beta", "studio.fireball.OneSwitch", .beta,
                feed: "https://fireball.studio/api/release_manager/studio.fireball.OneSwitchOfficial.xml?beta=1",
                publicKey: oneSwitchPublicKey,
                audit: "docs/app-audits/studio-fireball-OneSwitch.md"),
        sparkle("MWeb Pro", "com.coderforart.MWeb3", .stable,
                feed: "https://cdn.mweb.im/sparkle/appcast.xml",
                publicKey: "O7fbVuj/XjWfn07exNHEEOKIQS1iApql/6OqwUPlAPc=",
                audit: "docs/app-audits/com-coderforart-MWeb3.md"),
        sparkle("Tower", "com.fournova.Tower3", .stable,
                feed: "https://updates.fournova.com/updates/tower3-mac/stable",
                audit: "docs/app-audits/com-fournova-Tower3.md"),
        sparkle("Tower Beta", "com.fournova.Tower3", .beta,
                feed: "https://updates.fournova.com/updates/tower3-mac/beta",
                audit: "docs/app-audits/com-fournova-Tower3.md"),
        sparkle("TickTick", "com.TickTick.task.mac", .stable,
                feed: "https://pull.ticktick.com/mac/release_note/mac_appcast.xml",
                publicKey: "IHV8qNhVDI3sztT4oiQOwV77bB2CKgFO7o8iTj9Crms=",
                audit: "docs/app-audits/com-TickTick-task-mac.md"),
        sparkle("Gifox 2", "com.gifox.gifox2", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.gifox.gifox2")!.absoluteString,
                publicKey: "ETerE7iTMAnI6LQbqIPFslNzz9mJrLxaWU5SSjscYvc=",
                audit: "docs/app-audits/com-gifox-gifox2.md"),
        electron("每日英语听力", "com.eusoft.ting.en", .stable,
                 url: "https://static.frdic.com/pkg/ting_en/", channel: "latest",
                 audit: "docs/app-audits/com-eusoft-ting-en.md"),
        electron("Alibaba Cloud Client", "com.alibaba-cloud.client", .stable,
                 url: "https://aliyun-client-assist-cn-shanghai.oss-cn-shanghai.aliyuncs.com/client/beta/releases/darwin/arm64/en/",
                 channel: "latest", copyGroup: "legacy",
                 audit: "docs/app-audits/com-alibaba-cloud-client.md"),
        electron("Alibaba Cloud Client", "com.alibaba-cloud.client", .stable,
                 url: "https://aliyun-client-assist-cn-shanghai.oss-cn-shanghai.aliyuncs.com/client/releases/darwin/arm64/en/",
                 channel: "latest", copyGroup: "production",
                 audit: "docs/app-audits/com-alibaba-cloud-client.md"),
        electron("石墨文档", "com.shimo.desktop.main", .stable,
                 url: "https://as.smvm.cn/panther/shimo/release/darwin/arm64", channel: "shimo",
                 audit: "docs/app-audits/com-shimo-desktop-main.md"),
        electron("有道云笔记", "ynote-desktop", .stable,
                 url: "https://artifact.lx.netease.com/download/ynote-electron", channel: "latest-arm64",
                 audit: "docs/app-audits/ynote-desktop.md"),
        // Audit: docs/app-audits/com-moonshot-kimichat.md
        electron("Kimi", "com.moonshot.kimichat", .stable,
                 url: "https://kimi-img.moonshot.cn/app/upgrade/", channel: "latest",
                 audit: "docs/app-audits/com-moonshot-kimichat.md"),
        // Audit: docs/app-audits/com-kimi-code-desktop.md. Both public regional
        // feeds were observed to match; the bundle declares the mainland URL.
        electron("Kimi Code", "com.kimi.code.desktop", .stable,
                 url: "https://code.kimi.com/kimi-code/desktop/", channel: "latest",
                 copyGroup: "mainland-cn", audit: "docs/app-audits/com-kimi-code-desktop.md"),
        electron("Kimi Code", "com.kimi.code.desktop", .stable,
                 url: "https://code.kimi.ai/kimi-code/desktop/", channel: "latest",
                 copyGroup: "global", audit: "docs/app-audits/com-kimi-code-desktop.md"),
        // Audit: docs/app-audits/com-qodercn-app.md
        electron("Qoder CN", "com.qodercn.app", .stable,
                 url: "https://static.qoder.com.cn/qoder-app/releases", channel: "latest",
                 audit: "docs/app-audits/com-qodercn-app.md"),
        // Audit: docs/app-audits/ai-capy-desktop.md
        electron("Capy", "ai.capy.desktop", .stable,
                 url: "https://d1lfowv2t69uz0.cloudfront.net/stable/", channel: "latest",
                 audit: "docs/app-audits/ai-capy-desktop.md"),
        electron("Capy Nightly", "ai.capy.desktop.nightly", .nightly,
                 url: "https://d1lfowv2t69uz0.cloudfront.net/nightly/", channel: "latest",
                 audit: "docs/app-audits/ai-capy-desktop.md"),
        // Audit: docs/app-audits/app-shift.md
        electron("Shift", "app.shift", .stable,
                 url: "https://shift-editor.github.io/shift/updates/release/darwin/arm64",
                 channel: "latest", audit: "docs/app-audits/app-shift.md"),
        electron("Shift Nightly", "app.shift.nightly", .nightly,
                 url: "https://shift-editor.github.io/shift/updates/nightly/darwin/arm64",
                 channel: "latest", audit: "docs/app-audits/app-shift.md"),
        // Audit: docs/app-audits/ai-thinkany-douchat.md. The old bundle keeps
        // reading the root feed while current copies use /thinkany.
        electron("Douchat", "ai.thinkany.douchat", .stable,
                 url: "https://cdn.douchat.ai", channel: "latest",
                 copyGroup: "legacy-root", audit: "docs/app-audits/ai-thinkany-douchat.md"),
        electron("Douchat", "ai.thinkany.douchat", .stable,
                 url: "https://cdn.douchat.ai/thinkany", channel: "latest",
                 copyGroup: "thinkany", audit: "docs/app-audits/ai-thinkany-douchat.md"),
        // Audit: docs/app-audits/ai-ducoro-desktop.md. `alpha` in release.json
        // is a maturity label; the audited updater has only the default feed.
        electron("Ducoro", "ai.ducoro.desktop", .stable,
                 url: "https://static.ducoro.ai/desktop", channel: "latest",
                 audit: "docs/app-audits/ai-ducoro-desktop.md"),
        // Audit: docs/app-audits/com-deepseek-dsh.md. The manifest channel is
        // literally `nightly`; it serves the stable/RC line, not a nightly app
        // track. Alpha copies use a different VendorProbe route.
        electron("DeepSeek Harness", "com.deepseek.dsh", .stable,
                 url: "https://download.deepseek.com/dsh-desk/feeds/mac-arm64/",
                 channel: "nightly", audit: "docs/app-audits/com-deepseek-dsh.md"),

        // Audit: docs/app-audits/com-luckymarmot-Paw.md. Current copies
        // declare an Ed25519 key; legacy Paw/RapidAPI copies carry DSA only.
        sparkle("RapidAPI for Mac", "com.luckymarmot.Paw", .stable,
                feed: "https://paw.cloud/api/v2/updates/appcast",
                publicKey: "EbtjNsFuPe0o0UZDSFr/514GIusvouXngkfdmiKApHY=",
                copyGroup: "ed25519", audit: "docs/app-audits/com-luckymarmot-Paw.md"),
        sparkle("Paw / RapidAPI for Mac", "com.luckymarmot.Paw", .stable,
                feed: "https://paw.cloud/api/v2/updates/appcast",
                copyGroup: "legacy-dsa", audit: "docs/app-audits/com-luckymarmot-Paw.md"),
        // Audit: docs/app-audits/org-sil-ukelele.md. The signed bundle's
        // literal quotation marks make its declared URL unusable.
        sparkle("Ukelele", "org.sil.ukelele", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "org.sil.ukelele")!.absoluteString,
                publicKey: "akGj2v0tJZhSIxt8IgV4Xx5lr7paN6sIshhWKJLPkVw=",
                audit: "docs/app-audits/org-sil-ukelele.md"),
        // Audit: docs/app-audits/com-MagicQuit.md. Both groups use the same
        // appcast, but only the newer ZIP installs ship its Ed25519 key.
        sparkle("MagicQuit", "com.MagicQuit", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.MagicQuit")!.absoluteString,
                publicKey: "wFrCgZt+qwG6/UbxYscLbW9m2ttAS5AvQMC9ROCZr7g=",
                copyGroup: "ed25519", audit: "docs/app-audits/com-MagicQuit.md"),
        sparkle("MagicQuit legacy DMG", "com.MagicQuit", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.MagicQuit")!.absoluteString,
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/com-MagicQuit.md"),

        // Audit: docs/app-audits/com-googlecode-iterm2.md. No query shard is
        // needed: the audit found it does not change the feed response. The
        // public key comes from the matching installed iTerm2 bundle.
        sparkle("iTerm2", "com.googlecode.iterm2", .stable,
                feed: "https://iterm2.com/appcasts/final_modern.xml",
                publicKey: "xdqAa0KXBPhMbUrutVTe87i6U7yWf7WKaCeRG7AAZ0w=",
                audit: "docs/app-audits/com-googlecode-iterm2.md"),
        sparkle("iTerm2 Test Release", "com.googlecode.iterm2", .beta,
                trackID: "test-release", feed: "https://iterm2.com/appcasts/testing_modern.xml",
                publicKey: "xdqAa0KXBPhMbUrutVTe87i6U7yWf7WKaCeRG7AAZ0w=",
                audit: "docs/app-audits/com-googlecode-iterm2.md"),
        sparkle("iTerm2 Nightly", "com.googlecode.iterm2", .nightly,
                feed: "https://iterm2.com/appcasts/nightly_modern.xml",
                publicKey: "xdqAa0KXBPhMbUrutVTe87i6U7yWf7WKaCeRG7AAZ0w=",
                audit: "docs/app-audits/com-googlecode-iterm2.md"),
        // Audit: docs/app-audits/company-thebrowser-Browser.md. Early Birds
        // requires enrollment and the observed feed path contains a UUID, so
        // only the general public stable feed is catalogued.
        sparkle("Arc", "company.thebrowser.Browser", .stable,
                feed: "https://releases.arc.net/updates.xml",
                audit: "docs/app-audits/company-thebrowser-Browser.md"),
        // Audit: docs/app-audits/company-thebrowser-dia.md. The invite-only RC
        // feed is omitted for the same reason as Arc's.
        sparkle("Dia Browser", "company.thebrowser.dia", .stable,
                feed: "https://releases.diabrowser.com/BoostBrowser-updates.xml",
                publicKey: "PuVxvsbwitqWEvMPriVhNzmiMiVp2AqD8psqG/qcS98=",
                audit: "docs/app-audits/company-thebrowser-dia.md"),
        // Audit: docs/app-audits/com-knollsoft-Rectangle.md
        sparkle("Rectangle", "com.knollsoft.Rectangle", .stable,
                feed: "https://rectangleapp.com/downloads/updates.xml",
                publicKey: "lpt9M3PhocbZ3MZiLH+crEqRfU11kfoNzGxSqiEIdvM=",
                audit: "docs/app-audits/com-knollsoft-Rectangle.md"),
        // Audit: docs/app-audits/com-colliderli-iina.md
        sparkle("IINA", "com.colliderli.iina", .stable,
                feed: "https://www.iina.io/appcast.xml",
                publicKey: "UpwCRYfYOg0OGgQHY6RUdrV29yPcdkvxGlEfq46r6a0=",
                audit: "docs/app-audits/com-colliderli-iina.md"),
        sparkle("IINA", "com.colliderli.iina", .beta,
                feed: "https://www.iina.io/appcast-beta.xml",
                publicKey: "UpwCRYfYOg0OGgQHY6RUdrV29yPcdkvxGlEfq46r6a0=",
                audit: "docs/app-audits/com-colliderli-iina.md"),
        // Audit: docs/app-audits/com-proxyman-NSProxy.md
        sparkle("Proxyman", "com.proxyman.NSProxy", .stable,
                feed: "https://proxyman.com/osx/version.xml",
                publicKey: "moo+qhr/G4+n9W2vxaHqPhJapVgAT/nHteYD0CBsZF4=",
                audit: "docs/app-audits/com-proxyman-NSProxy.md"),
        // Audit: docs/app-audits/app-monitorcontrol-MonitorControl.md. The
        // current feed has no beta-tagged item; see uncoveredTracks below.
        sparkle("MonitorControl", "app.monitorcontrol.MonitorControl", .stable,
                feed: "https://monitorcontrol.app/appcast2.xml",
                publicKey: "ITSTMp8AypsLawojJ+UR3tm2mN18AFoNMvXf1G3t62s=",
                audit: "docs/app-audits/app-monitorcontrol-MonitorControl.md"),
        // Audit: docs/app-audits/com-JH-RuntimeViewer.md
        sparkle("RuntimeViewer", "com.JH.RuntimeViewer", .stable,
                feed: "https://mxiris-reverse-engineering.github.io/RuntimeViewer/appcast.xml",
                audit: "docs/app-audits/com-JH-RuntimeViewer.md"),
        sparkle("RuntimeViewer", "com.JH.RuntimeViewer", .beta,
                feed: "https://mxiris-reverse-engineering.github.io/RuntimeViewer/appcast.xml",
                channelNames: ["beta"], audit: "docs/app-audits/com-JH-RuntimeViewer.md"),
        // Audit: docs/app-audits/plus-yellow-AirBuild.md
        sparkle("AirBuild", "plus.yellow.AirBuild", .stable,
                feed: "https://release.air.build/macos/appcast.xml",
                publicKey: "xPc2c4nfaYOLmG2PTK3uDRxSaMsTgeq1qvZ/pFjFk7I=",
                audit: "docs/app-audits/plus-yellow-AirBuild.md"),
        sparkle("AirBuild", "plus.yellow.AirBuild", .beta,
                feed: "https://release.air.build/macos/appcast.xml",
                channelNames: ["beta"],
                publicKey: "xPc2c4nfaYOLmG2PTK3uDRxSaMsTgeq1qvZ/pFjFk7I=",
                audit: "docs/app-audits/plus-yellow-AirBuild.md"),
        sparkle("AdGuard", "com.adguard.mac.adguard", .stable,
                feed: "https://static.adtidy.org/mac/release/adguard-release-appcast.xml",
                publicKey: adGuardKey, audit: adGuardAudit),
        sparkle("AdGuard", "com.adguard.mac.adguard", .beta,
                feed: "https://static.adtidy.org/mac/beta/adguard-beta-appcast.xml",
                publicKey: adGuardKey, audit: adGuardAudit),
        sparkle("AdGuard", "com.adguard.mac.adguard", .nightly,
                feed: "https://static.adtidy.org/mac/nightly/adguard-nightly-appcast.xml",
                publicKey: adGuardKey, audit: adGuardAudit),
        sparkle("AdGuard", "com.adguard.mac.adguard", .stable,
                feed: "https://static.adtidy.org/mac/adguard-release-appcast.xml",
                publicKey: adGuardKey, copyGroup: "legacy-feed", audit: adGuardAudit),
        sparkle("AdGuard", "com.adguard.mac.adguard", .beta,
                feed: "https://static.adtidy.org/mac/adguard-beta-appcast.xml",
                publicKey: adGuardKey, copyGroup: "legacy-feed", audit: adGuardAudit),
        sparkle("AdGuard", "com.adguard.mac.adguard", .stable,
                feed: "https://static.adguard.com/mac/adguard-release-appcast.xml",
                publicKey: adGuardKey, copyGroup: "legacy-adguard-cdn", audit: adGuardAudit),
        // Audit: docs/app-audits/com-superlogical-rex.md
        sparkle("Rex", "com.superlogical.rex", .stable,
                feed: "https://blob.superlogical.com/public/rex-app/stable-arm64/appcast.xml",
                publicKey: "jG2oqfrStpD6pfzWIBAHHbER3yTLaZWToni8eZiBzxE=",
                audit: "docs/app-audits/com-superlogical-rex.md"),
        sparkle("Rex", "com.superlogical.rex", .preview,
                feed: "https://blob.superlogical.com/public/rex-app/preview-arm64/appcast.xml",
                publicKey: "jG2oqfrStpD6pfzWIBAHHbER3yTLaZWToni8eZiBzxE=",
                audit: "docs/app-audits/com-superlogical-rex.md"),
        sparkle("Rex Bleeding Edge", "com.superlogical.rex", .nightly,
                trackID: "snapshot", feed: "https://blob.superlogical.com/public/rex-app/snapshot-arm64/appcast.xml",
                publicKey: "jG2oqfrStpD6pfzWIBAHHbER3yTLaZWToni8eZiBzxE=",
                audit: "docs/app-audits/com-superlogical-rex.md"),
        sparkle("Rex", "com.superlogical.rex", .stable,
                feed: "https://blob.superlogical.com/public/rex-app/stable/appcast.xml",
                publicKey: "jG2oqfrStpD6pfzWIBAHHbER3yTLaZWToni8eZiBzxE=",
                copyGroup: "universal", audit: "docs/app-audits/com-superlogical-rex.md"),
        sparkle("Rex", "com.superlogical.rex", .preview,
                feed: "https://blob.superlogical.com/public/rex-app/preview/appcast.xml",
                publicKey: "jG2oqfrStpD6pfzWIBAHHbER3yTLaZWToni8eZiBzxE=",
                copyGroup: "universal", audit: "docs/app-audits/com-superlogical-rex.md"),
        sparkle("Rex Bleeding Edge", "com.superlogical.rex", .nightly,
                trackID: "snapshot", feed: "https://blob.superlogical.com/public/rex-app/snapshot/appcast.xml",
                publicKey: "jG2oqfrStpD6pfzWIBAHHbER3yTLaZWToni8eZiBzxE=",
                copyGroup: "universal", audit: "docs/app-audits/com-superlogical-rex.md"),
        // Audit: docs/app-audits/org-p0deje-Maccy.md
        sparkle("Maccy", "org.p0deje.Maccy", .stable,
                feed: "https://raw.githubusercontent.com/p0deje/Maccy/master/appcast.xml",
                audit: "docs/app-audits/org-p0deje-Maccy.md"),
        // Audit: docs/app-audits/app-trellisui-trelliswm.md. The newer domain
        // is in current bundles; the older URL remains a byte-identical alias.
        sparkle("TrellisWM", "app.trellisui.trelliswm", .stable,
                feed: "https://trelliswm.app/appcast.xml",
                audit: "docs/app-audits/app-trellisui-trelliswm.md"),
        // Audit: docs/app-audits/com-aone-keka.md. Dev builds read this same
        // untagged feed and resolve to stable; there is no separate dev feed.
        sparkle("Keka", "com.aone.keka", .stable,
                feed: "https://u.keka.io",
                publicKey: "PJ6aXb+39SYsZE/LswCK3Oiw5hjkfwgZ89LpMS58+z0=",
                audit: "docs/app-audits/com-aone-keka.md"),
        // Audit: docs/app-audits/com-vivaldi-Vivaldi.md. Snapshot is a separate
        // audited bundle ID, with its own public feed.
        sparkle("Vivaldi", "com.vivaldi.Vivaldi", .stable,
                feed: "https://update.vivaldi.com/update/1.0/public/mac/appcast.xml",
                audit: "docs/app-audits/com-vivaldi-Vivaldi.md"),
        sparkle("Vivaldi Snapshot", "com.vivaldi.Vivaldi.snapshot", .preview,
                trackID: "snapshot",
                feed: "https://update.vivaldi.com/update/1.0/snapshot/mac/appcast.xml",
                audit: "docs/app-audits/com-vivaldi-Vivaldi.md"),
        // Audit: docs/app-audits/com-obsproject-obs-studio.md. The arm64 feed
        // is the supported host's observed feed; the x86_64 feed is excluded.
        sparkle("OBS", "com.obsproject.obs-studio", .stable,
                feed: "https://obsproject.com/osx_update/updates_arm64_v2.xml",
                channelNames: ["stable"],
                publicKey: "HQ5/Ba9VHOuEWaM0jtVjZzgHKFJX9YTl+HNVpgNF0iM=",
                audit: "docs/app-audits/com-obsproject-obs-studio.md"),
        sparkle("OBS", "com.obsproject.obs-studio", .beta,
                feed: "https://obsproject.com/osx_update/updates_arm64_v2.xml",
                channelNames: ["beta"],
                publicKey: "HQ5/Ba9VHOuEWaM0jtVjZzgHKFJX9YTl+HNVpgNF0iM=",
                audit: "docs/app-audits/com-obsproject-obs-studio.md"),
        // Audit: docs/app-audits/fr-handbrake-HandBrake.md. Use arm64 feeds;
        // the snapshot package is a distinct public track but shares the ID.
        sparkle("HandBrake", "fr.handbrake.HandBrake", .stable,
                feed: "https://handbrake.fr/appcast.arm64.xml",
                publicKey: "aeDqvDkdHhSaNiWXf13dD72+hwWhLz6jD4sdHGP+Vbg=",
                audit: "docs/app-audits/fr-handbrake-HandBrake.md"),
        sparkle("HandBrake Snapshot", "fr.handbrake.HandBrake", .nightly,
                trackID: "snapshot", feed: "https://handbrake.fr/appcast_unstable.arm64.xml",
                publicKey: "aeDqvDkdHhSaNiWXf13dD72+hwWhLz6jD4sdHGP+Vbg=",
                audit: "docs/app-audits/fr-handbrake-HandBrake.md"),
        // Audit: docs/app-audits/ai-openclaw-mac.md. Both public Apple Silicon
        // copy groups are indexed; Intel's x86_64 feed is outside host support.
        sparkle("OpenClaw Universal", "ai.openclaw.mac", .stable,
                feed: "https://raw.githubusercontent.com/openclaw/openclaw/main/appcast.xml",
                copyGroup: "universal", audit: "docs/app-audits/ai-openclaw-mac.md"),
        sparkle("OpenClaw arm64", "ai.openclaw.mac", .stable,
                feed: "https://raw.githubusercontent.com/openclaw/openclaw/main/appcast-arm64.xml",
                copyGroup: "arm64", audit: "docs/app-audits/ai-openclaw-mac.md"),
        // Audit: docs/app-audits/asc-onlyoffice-ONLYOFFICE.md. The old Intel
        // appcast still supplies the bridge to the current Intel feed.
        sparkle("ONLYOFFICE Apple Silicon", "asc.onlyoffice.ONLYOFFICE", .stable,
                feed: "https://download.onlyoffice.com/install/desktop/editors/mac/arm/onlyoffice.xml",
                publicKey: "N2LfKoNN6LkD5qNMjt+lEh6LYrQMEFNCEXQ3Kk6nTlM=",
                copyGroup: "arm64", audit: "docs/app-audits/asc-onlyoffice-ONLYOFFICE.md"),
        sparkle("ONLYOFFICE Intel", "asc.onlyoffice.ONLYOFFICE", .stable,
                feed: "https://download.onlyoffice.com/install/desktop/editors/mac/x86_64/onlyoffice.xml",
                publicKey: "N2LfKoNN6LkD5qNMjt+lEh6LYrQMEFNCEXQ3Kk6nTlM=",
                copyGroup: "intel", audit: "docs/app-audits/asc-onlyoffice-ONLYOFFICE.md"),
        sparkle("ONLYOFFICE Legacy Intel", "asc.onlyoffice.ONLYOFFICE", .stable,
                feed: "https://download.onlyoffice.com/install/desktop/editors/mac/onlyoffice.xml",
                publicKey: "N2LfKoNN6LkD5qNMjt+lEh6LYrQMEFNCEXQ3Kk6nTlM=",
                copyGroup: "legacy-intel", audit: "docs/app-audits/asc-onlyoffice-ONLYOFFICE.md"),
        // Audit: docs/app-audits/com-superduper-superwhisper.md. Beta feed and
        // preference mapping were not established; see uncoveredTracks.
        sparkle("Superwhisper", "com.superduper.superwhisper", .stable,
                feed: "https://superwhisper.com/appcast.xml",
                publicKey: "LaNqajeJmIalBugxXQ/11U9E7xKcnzBiVMsY1DkpWQM=",
                audit: "docs/app-audits/com-superduper-superwhisper.md"),
        // Audit: docs/app-audits/com-steipete-codexbar.md
        sparkle("CodexBar", "com.steipete.codexbar", .stable,
                feed: "https://raw.githubusercontent.com/steipete/CodexBar/main/appcast.xml",
                audit: "docs/app-audits/com-steipete-codexbar.md"),
        // Audit: docs/app-audits/com-tddworks-claudebar.md
        sparkle("ClaudeBar", "com.tddworks.claudebar", .stable,
                feed: "https://tddworks.github.io/ClaudeBar/appcast.xml",
                audit: "docs/app-audits/com-tddworks-claudebar.md"),
        // Audit: docs/app-audits/com-prakashjoshipax-VoiceInk.md
        sparkle("VoiceInk", "com.prakashjoshipax.VoiceInk", .stable,
                feed: "https://beingpax.github.io/VoiceInk/appcast.xml",
                audit: "docs/app-audits/com-prakashjoshipax-VoiceInk.md"),
        // Audit: docs/app-audits/uk-co-bzwrd-macperfmonitor.md
        sparkle("Mac Performance Monitor", "uk.co.bzwrd.macperfmonitor", .stable,
                feed: "https://github.com/Zesty0wl/mac-performance-monitor/releases/latest/download/appcast.xml",
                audit: "docs/app-audits/uk-co-bzwrd-macperfmonitor.md"),
        // Audit: docs/app-audits/com-github-CopilotForXcode.md
        sparkle("GitHub Copilot for Xcode", "com.github.CopilotForXcode", .stable,
                feed: "https://githubcopilotide.z13.web.core.windows.net/appcast.xml",
                audit: "docs/app-audits/com-github-CopilotForXcode.md"),
        sparkle("GitHub Copilot for Xcode", "com.github.CopilotForXcode", .beta,
                trackID: "prerelease",
                feed: "https://githubcopilotide.z13.web.core.windows.net/appcast.xml",
                channelNames: ["prerelease"], audit: "docs/app-audits/com-github-CopilotForXcode.md"),
        // Audit: docs/app-audits/com-goodsnooze-MacWhisper.md
        sparkle("MacWhisper", "com.goodsnooze.MacWhisper", .stable,
                feed: "https://macwhisper-site.vercel.app/appcast.xml",
                audit: "docs/app-audits/com-goodsnooze-MacWhisper.md"),
        // Audit: docs/app-audits/ai-perplexity-macv3.md
        sparkle("Perplexity", "ai.perplexity.macv3", .stable,
                feed: "https://macos-download.perplexity.ai/appcast.xml",
                audit: "docs/app-audits/ai-perplexity-macv3.md"),
        // Audit: docs/app-audits/com-typewhisper-mac.md
        sparkle("TypeWhisper", "com.typewhisper.mac", .stable,
                feed: "https://typewhisper.github.io/typewhisper-mac/appcast.xml",
                audit: "docs/app-audits/com-typewhisper-mac.md"),
        sparkle("TypeWhisper", "com.typewhisper.mac", .rc,
                trackID: "release-candidate",
                feed: "https://typewhisper.github.io/typewhisper-mac/appcast.xml",
                channelNames: ["release-candidate"], audit: "docs/app-audits/com-typewhisper-mac.md"),
        sparkle("TypeWhisper", "com.typewhisper.mac", .nightly,
                trackID: "daily",
                feed: "https://typewhisper.github.io/typewhisper-mac/appcast.xml",
                channelNames: ["daily"], audit: "docs/app-audits/com-typewhisper-mac.md"),
        // Audit: docs/app-audits/com-robinebers-openusage.md
        sparkle("OpenUsage", "com.robinebers.openusage", .stable,
                feed: "https://robinebers.github.io/openusage/appcast.xml",
                audit: "docs/app-audits/com-robinebers-openusage.md"),
        sparkle("OpenUsage", "com.robinebers.openusage", .beta,
                feed: "https://robinebers.github.io/openusage/appcast.xml",
                channelNames: ["beta"], audit: "docs/app-audits/com-robinebers-openusage.md"),
        // Audit: docs/app-audits/app-supabit-supacode.md
        sparkle("Supacode", "app.supabit.supacode", .stable,
                feed: "https://supacode.sh/download/latest/appcast.xml",
                audit: "docs/app-audits/app-supabit-supacode.md"),
        sparkle("Supacode Tip", "app.supabit.supacode", .preview,
                trackID: "tip", feed: "https://supacode.sh/download/latest/appcast.xml",
                channelNames: ["tip"], audit: "docs/app-audits/app-supabit-supacode.md"),
        // Audit: docs/app-audits/com-readdle-PDFExpert-Mac.md. Use the live
        // pem3 feed that supersedes the app's frozen public URL.
        sparkle("PDF Expert", "com.readdle.PDFExpert-Mac", .stable,
                feed: "https://downloads.pdfexpert.com/pem3/release/appcast.xml",
                publicKey: "K5sdt9UTWp/TcP48oRVycKUqWUbi0Tp37zrWtFYCCfw=",
                audit: "docs/app-audits/com-readdle-PDFExpert-Mac.md"),
        // Audit: docs/app-audits/app-codeedit-CodeEdit.md. Its only track is
        // labelled `dev` in the feed; this does not mean a beta release.
        sparkle("CodeEdit", "app.codeedit.CodeEdit", .stable,
                feed: "https://github.com/CodeEditApp/CodeEdit/releases/latest/download/appcast.xml",
                channelNames: ["dev"], audit: "docs/app-audits/app-codeedit-CodeEdit.md"),
        // Audit: docs/app-audits/com-dinoki-osaurus.md
        sparkle("Osaurus", "com.dinoki.osaurus", .stable,
                feed: "https://osaurus-ai.github.io/osaurus/appcast.xml",
                channelNames: ["release"], audit: "docs/app-audits/com-dinoki-osaurus.md"),
        // Audit: docs/app-audits/com-coconut-flavour-coconutBattery.md
        sparkle("coconutBattery", "com.coconut-flavour.coconutBattery", .stable,
                feed: "https://coconut-flavour.com/updates/coconutBattery_4.xml",
                audit: "docs/app-audits/com-coconut-flavour-coconutBattery.md"),
        // Audit: docs/app-audits/com-daisydiskapp-DaisyDiskStandAlone.md
        sparkle("DaisyDisk", "com.daisydiskapp.DaisyDiskStandAlone", .stable,
                feed: "https://daisydiskapp.com/downloads/appcastFeed.php",
                audit: "docs/app-audits/com-daisydiskapp-DaisyDiskStandAlone.md"),
        // Audit: docs/app-audits/com-supercmd-SuperCmd.md. v1 is Electron and
        // detection-only; only the v2 Sparkle bundles are catalogued.
        sparkle("SuperCmd", "com.supercmd.SuperCmd", .stable,
                feed: "https://raw.githubusercontent.com/SuperCmdLabs/supercmd-v2-releases/main/appcast.xml",
                publicKey: "SuZyMrxjljAlwkHsFMWbEppSMnTnT9jp/Q8L9NLa1VI=",
                audit: "docs/app-audits/com-supercmd-SuperCmd.md"),
        sparkle("SuperCmd Beta", "com.supercmd.SuperCmd.beta", .beta,
                feed: "https://raw.githubusercontent.com/SuperCmdLabs/supercmd-v2-releases/main/appcast-beta.xml",
                publicKey: "SuZyMrxjljAlwkHsFMWbEppSMnTnT9jp/Q8L9NLa1VI=",
                audit: "docs/app-audits/com-supercmd-SuperCmd.md"),
        // Audit: docs/app-audits/com-superoutman-ShiftBar-prototype.md
        sparkle("ShiftBar", "com.superoutman.ShiftBar.prototype", .stable,
                feed: "https://github.com/Superoutman/ShiftBar/releases/latest/download/appcast.xml",
                audit: "docs/app-audits/com-superoutman-ShiftBar-prototype.md"),
        // Audit: docs/app-audits/com-swiftvm-app.md
        sparkle("SwiftVM", "com.swiftvm.app", .stable,
                feed: "https://github.com/swiftvm-app/swiftvm/releases/latest/download/appcast.xml",
                publicKey: "tFq+VHZspKMGDj7ZF/SVMLTzjdFXEadBu5vMGOMHU2g=",
                audit: "docs/app-audits/com-swiftvm-app.md"),
        sparkle("SwiftVM", "com.swiftvm.app", .beta,
                feed: "https://github.com/swiftvm-app/swiftvm/releases/download/beta-channel/appcast-beta.xml",
                channelNames: ["beta"],
                publicKey: "tFq+VHZspKMGDj7ZF/SVMLTzjdFXEadBu5vMGOMHU2g=",
                audit: "docs/app-audits/com-swiftvm-app.md"),
        // Audit: docs/app-audits/org-cindori-Sensei.md
        sparkle("Sensei", "org.cindori.Sensei", .stable,
                feed: "https://cdn.cindori.com/apps/sensei/updates/update.xml",
                audit: "docs/app-audits/org-cindori-Sensei.md"),
        // Audit: docs/app-audits/com-cindori-Backdrop.md
        sparkle("Backdrop", "com.cindori.Backdrop", .stable,
                feed: "https://cdn.cindori.com/apps/backdrop/updates/update.xml",
                publicKey: "0tE8tm68wzs86WvnbDQL4vK4/yErTHLNc/0XrZ8mPOE=",
                audit: "docs/app-audits/com-cindori-Backdrop.md"),
        // Audit: docs/app-audits/run-kuvo-app.md. The live Box feed replaces
        // the appcast still named by older Box builds.
        sparkle("Kuvo Box", "run.kuvo.app", .stable,
                feed: "https://github.com/serhatandic/box/releases/latest/download/appcast.xml",
                publicKey: "uG/YbzL4kf+DAYCiTTfK8ztEOBo96hkEAuKk9rw9BE4=",
                audit: "docs/app-audits/run-kuvo-app.md"),
        // Audit: docs/app-audits/run-kuvo-code.md
        sparkle("Kuvo Code", "run.kuvo.code", .stable,
                feed: "https://github.com/serhatandic/kuvo-code/releases/latest/download/appcast.xml",
                publicKey: "uG/YbzL4kf+DAYCiTTfK8ztEOBo96hkEAuKk9rw9BE4=",
                audit: "docs/app-audits/run-kuvo-code.md"),
        sparkle("Kuvo Code", "run.kuvo.code", .beta,
                feed: "https://github.com/serhatandic/kuvo-code/releases/latest/download/appcast.xml",
                channelNames: ["beta"],
                publicKey: "uG/YbzL4kf+DAYCiTTfK8ztEOBo96hkEAuKk9rw9BE4=",
                audit: "docs/app-audits/run-kuvo-code.md"),
        // Audit: docs/app-audits/com-xx-seedmux.md. Only the arm64 feed is
        // in scope for the supported Apple Silicon runner.
        sparkle("Seedmux", "com.xx.seedmux", .stable,
                feed: "https://github.com/wishworldbetter/seedmux/releases/latest/download/appcast.xml",
                audit: "docs/app-audits/com-xx-seedmux.md"),
        // Audit: docs/app-audits/sb-moe-tamio.md
        sparkle("Tamio", "sb.moe.tamio", .stable,
                feed: "https://github.com/missuo/tamio/releases/latest/download/appcast.xml",
                publicKey: "FGnM3UVskuCdONiYX+6KbArkar0D5lYS73IeqOmWrps=",
                audit: "docs/app-audits/sb-moe-tamio.md"),
        sparkle("CleanMyMac X Chinese", "com.macpaw.zh.CleanMyMac4", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.macpaw.zh.CleanMyMac4")!.absoluteString,
                publicKey: "/CtCWXroYXnlMjO01u5yQUBlnBsCtU6CswozJ3dz8bE=",
                audit: "docs/app-audits/com-macpaw-zh-CleanMyMac4.md"),
        sparkle("CleanMyMac X Chinese (legacy)", "com.macpaw.zh.CleanMyMac4", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.macpaw.zh.CleanMyMac4")!.absoluteString,
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/com-macpaw-zh-CleanMyMac4.md"),
        sparkle("网易有道翻译", "com.youdao.YoudaoDict", .stable,
                feed: "https://codown.youdao.com/cidian/download/updater/macdictAppcast.xml",
                publicKey: "EB+KeXbdSume9CooK8pXf512Vk9u820JDkYg5CIcTqY=",
                audit: "docs/app-audits/com-youdao-YoudaoDict.md"),
        // Audit: docs/app-audits/com-loon-Loon.md
        sparkle("Loon", "com.loon.Loon", .stable,
                feed: "https://raw.githubusercontent.com/Loon0x00/Loon4Mac/refs/heads/main/appcast.xml",
                publicKey: "uEraTruMBhN4ATxXmON6F27zstasLdhxCx/yht+cEJE=",
                audit: "docs/app-audits/com-loon-Loon.md"),
        sparkle("AirStats", "com.airstat.AirStats", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.airstat.AirStats")!.absoluteString,
                publicKey: "Qhygt891m7jN7eTbSK4OKLjHwzU9HEOvRyJtSoib8kM=",
                audit: "docs/app-audits/com-airstat-AirStats.md"),
        sparkle("AirStats (legacy)", "com.airstat.AirStats", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.airstat.AirStats")!.absoluteString,
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/com-airstat-AirStats.md"),
        sparkle("Applite", "dev.aerolite.Applite", .stable,
                feed: "https://milanvarady.github.io/Applite/appcast.xml",
                publicKey: "f86A7o96S0KaqAbZ0lKfk7CHCATKkpmRQIiBaSx9J44=",
                audit: "docs/app-audits/dev-aerolite-Applite.md"),
        sparkle("Cadran", "ilyomix.Cadran", .stable,
                feed: "https://github.com/Ilyomix/Cadran-releases/releases/latest/download/appcast.xml",
                publicKey: "Ehd4J/HqSnesrVl2CQ2KIRQm0RnkWl0K0GoQUtwlynw=",
                audit: "docs/app-audits/ilyomix-Cadran.md"),
        sparkle("Capso", "com.awesomemacapps.capso", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.awesomemacapps.capso")!.absoluteString,
                publicKey: "c3xaKUJIOJ3qF9+51iLr1/CxskdbxDaHDjeU5Wqx9aE=",
                audit: "docs/app-audits/com-awesomemacapps-capso.md"),
        sparkle("Capso (legacy)", "com.awesomemacapps.capso", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.awesomemacapps.capso")!.absoluteString,
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/com-awesomemacapps-capso.md"),
        sparkle("Clipy", "com.clipy-app.Clipy", .stable,
                feed: "https://clipy-app.com/appcast.xml",
                publicKey: "IxLVywb2tpxuJi02oxH/bAZ2OEyhY6/MoVTLMaQnbSU=",
                audit: "docs/app-audits/com-clipy-app-Clipy.md"),
        sparkle("Clipy (legacy)", "com.clipy-app.Clipy", .stable,
                feed: "https://clipy-app.com/appcast.xml",
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/com-clipy-app-Clipy.md"),
        sparkle("Keyboard Cowboy", "com.zenangst.Keyboard-Cowboy", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.zenangst.Keyboard-Cowboy")!.absoluteString,
                publicKey: "ZxEpbxbd8TIwNev9bkzaLrHAaQUK/x0wBTHb4anScsc=",
                audit: "docs/app-audits/com-zenangst-Keyboard-Cowboy.md"),
        sparkle("Keyboard Cowboy (legacy)", "com.zenangst.Keyboard-Cowboy", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.zenangst.Keyboard-Cowboy")!.absoluteString,
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/com-zenangst-Keyboard-Cowboy.md"),
        sparkle("KiwiDesk", "com.kiwicanopy.kiwidesk", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.kiwicanopy.kiwidesk")!.absoluteString,
                publicKey: "ROU/g1Y79H9TFrN8zIvD5Cl8yJKi8BrAicyFUBQ9l9A=",
                audit: "docs/app-audits/com-kiwicanopy-kiwidesk.md"),
        sparkle("KiwiDesk (legacy)", "com.kiwicanopy.kiwidesk", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.kiwicanopy.kiwidesk")!.absoluteString,
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/com-kiwicanopy-kiwidesk.md"),
        sparkle("OhMyShot", "io.github.fzlzjerry.ohmyshot", .stable,
                feed: "https://www.ohmyshot.org/updates/appcast",
                signedFeedPublicKey: "2sNqLZr4VfSBupLojvk+g1kgp5jEbmr9yebFxdH2Mxs=",
                audit: "docs/app-audits/io-github-fzlzjerry-ohmyshot.md"),
        sparkle("OpenDisplay", "com.peetzweg.opensidecar.mac", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.peetzweg.opensidecar.mac")!.absoluteString,
                publicKey: "rYxlIePmwzi2bRo/qIsuY2TqTnQ34li2gQhJpGBiumw=",
                audit: "docs/app-audits/com-peetzweg-opensidecar-mac.md"),
        sparkle("OpenDisplay (legacy)", "com.peetzweg.opensidecar.mac", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.peetzweg.opensidecar.mac")!.absoluteString,
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/com-peetzweg-opensidecar-mac.md"),
        sparkle("Peel", "com.tuguidragos.Peel", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.tuguidragos.Peel")!.absoluteString,
                signedFeedPublicKey: "eAlTd7muV2cH25kXo/VTc9vwbLIbpwYDw9Z0PHQ5hVE=",
                audit: "docs/app-audits/com-tuguidragos-Peel.md"),
        sparkle("Peel (legacy)", "com.tuguidragos.Peel", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.tuguidragos.Peel")!.absoluteString,
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/com-tuguidragos-Peel.md"),
        sparkle("PortKiller", "com.portkiller.app", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.portkiller.app")!.absoluteString,
                publicKey: "F/FTbv7ZnucHLHqUmAF0w3peyir2Jxsf1k3J5TU85U0=",
                audit: "docs/app-audits/com-portkiller-app.md"),
        sparkle("PortKiller (legacy)", "com.portkiller.app", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "com.portkiller.app")!.absoluteString,
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/com-portkiller-app.md"),
        sparkle("Purge", "io.getpurge.app", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "io.getpurge.app")!.absoluteString,
                publicKey: "rkjBm25Uagl/vCfXNQ5DtKZSBhO8EDt29ucUJhF98qI=",
                audit: "docs/app-audits/io-getpurge-app.md"),
        sparkle("Purge (legacy)", "io.getpurge.app", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "io.getpurge.app")!.absoluteString,
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/io-getpurge-app.md"),
        sparkle("SiliconScope", "ai.calidalab.SiliconScope", .stable,
                feed: "https://github.com/kennss/SiliconScope/releases/latest/download/appcast.xml",
                publicKey: "mhjyc+aHQkMYFZInv/15en9GVk/9eBEQN10QLOFwWJU=",
                audit: "docs/app-audits/ai-calidalab-SiliconScope.md"),
        sparkle("SiliconScope (legacy)", "ai.calidalab.SiliconScope", .stable,
                feed: SparkleFeedCatalog.feed(forBundleID: "ai.calidalab.WhisPlayInfo")!.absoluteString,
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/ai-calidalab-SiliconScope.md"),
        sparkle("Tactile", "com.masonchen.Tactile", .stable,
                feed: "https://raw.githubusercontent.com/Mason363/Tactile/main/appcast.xml",
                publicKey: "v7hdSqV92lab8k/rrg9bWJr7L1vdqLNZ28b3b3hn+5g=",
                audit: "docs/app-audits/com-masonchen-Tactile.md"),
        sparkle("Tactile (legacy)", "com.masonchen.Tactile", .stable,
                feed: "https://raw.githubusercontent.com/Mason363/Tactile/main/appcast.xml",
                copyGroup: "legacy-no-key", usesRecordedSparkleKey: false,
                audit: "docs/app-audits/com-masonchen-Tactile.md"),
    ] + rogueAmoebaStable.map { app in
        sparkle(app.name, app.id, .stable, feed: SparkleFeedCatalog.feed(forBundleID: app.id)!.absoluteString,
                audit: rogueAmoebaAudit)
    }).sorted { $0.recipeID < $1.recipeID }

    /// Entire rows excluded because their audit does not establish a live public
    /// feed that this catalog can honestly monitor.
    static let uncoveredRows: [Gap] = [
        Gap(
            bundleID: "now.typeless.desktop", trackID: "sparkle-row",
            auditDocument: "docs/app-audits/now-typeless-desktop.md",
            reason: "The index groups Typeless here, but its audit says the active source is a VendorProbe electron-builder feed, not Sparkle; VendorProbe is outside this inventory."),
        Gap(
            bundleID: "com.openai.atlas", trackID: "stable",
            auditDocument: "docs/app-audits/com-openai-atlas.md",
            reason: "OpenAI stopped the app and the audited appcast is frozen; this is a sunset feed, not a current update source."),
    ]

    /// Tracks named by an audit but intentionally not represented as live feed
    /// entries because the public feed or the track itself is not established.
    static let uncoveredTracks: [Gap] = [
        Gap(
            bundleID: "org.m0k.transmission", trackID: "nightly",
            auditDocument: transmissionAudit,
            reason: "Jenkins publishes ad-hoc macOS snapshots with a commit hash, no Developer ID, and a DSA-only key. The shared Sparkle appcast lists stable releases only."),
        Gap(
            bundleID: "org.m0k.transmission", trackID: "legacy-unsigned",
            auditDocument: transmissionAudit,
            reason: "The Intel 2.42 package lacks a signing Team and an EdDSA anchor. Detection uses the current HTTPS feed; this copy cannot authenticate an automatic install."),
        Gap(
            bundleID: "com.panic.Transmit", trackID: "legacy-4",
            auditDocument: "docs/app-audits/com-panic-Transmit.md",
            reason: "Panic discontinued Transmit 4. Its separate public feed is frozen at 4.4.13."),
        Gap(
            bundleID: "com.panic.Transmit", trackID: "transmit-6-beta",
            auditDocument: "docs/app-audits/com-panic-Transmit.md",
            reason: "Panic closed the public Transmit 6 beta. The public product query returns 404."),
        Gap(
            bundleID: "com.fournova.Tower3", trackID: "alpha,development",
            auditDocument: "docs/app-audits/com-fournova-Tower3.md",
            reason: "Tower supports managed release channels configured with an access token. Public stable and beta never substitute for such a channel."),
        Gap(
            bundleID: "com.fournova.Tower2", trackID: "stable,beta",
            auditDocument: "docs/app-audits/com-fournova-Tower3.md",
            reason: "The separately licensed Tower 2 stable and beta feeds are frozen at the 2019 build 362."),
        Gap(
            bundleID: "org.sil.ukelele", trackID: "beta",
            auditDocument: "docs/app-audits/org-sil-ukelele.md",
            reason: "The shared appcast retains historical beta items whose enclosures all returned 404. Beta copies can graduate to the current stable release, which is monitored."),
        Gap(
            bundleID: "com.rogueamoeba.soundsource", trackID: "legacy-5",
            auditDocument: rogueAmoebaAudit,
            reason: "SoundSource 5 is retired and its last signed app excludes macOS 27 onward. Its version-qualified public feed is available on supported older hosts."),
        Gap(
            bundleID: "com.kimi.code.desktop", trackID: "canary",
            auditDocument: "docs/app-audits/com-kimi-code-desktop.md",
            reason: "The canary builds are in a private GitHub repository; no public feed is available."),
        Gap(
            bundleID: "company.thebrowser.Browser", trackID: "rc",
            auditDocument: "docs/app-audits/company-thebrowser-Browser.md",
            reason: "Early Birds requires enrollment and the only observed RC feed URL contains a copy-specific UUID; no general public RC endpoint is established."),
        Gap(
            bundleID: "company.thebrowser.dia", trackID: "rc",
            auditDocument: "docs/app-audits/company-thebrowser-dia.md",
            reason: "Early Birds requires enrollment and the only observed RC feed URL contains a copy-specific UUID; no general public RC endpoint is established."),
        Gap(
            bundleID: "ai.deepseek.dsh", trackID: "alpha",
            auditDocument: "docs/app-audits/com-deepseek-dsh.md",
            reason: "Alpha uses the versioned-DMG VendorProbe route; the shared Electron nightly feed is stale for alpha builds."),
        Gap(
            bundleID: "ai.openclaw.mac", trackID: "beta,extended-stable",
            auditDocument: "docs/app-audits/ai-openclaw-mac.md",
            reason: "The app supports these Sparkle labels, but the audited public feed has no tagged beta or extended-stable items."),
        Gap(
            bundleID: "com.superduper.superwhisper", trackID: "beta",
            auditDocument: "docs/app-audits/com-superduper-superwhisper.md",
            reason: "The beta preference/feed mapping is unverified and no public beta feed was established."),
        Gap(
            bundleID: "app.monitorcontrol.MonitorControl", trackID: "beta",
            auditDocument: "docs/app-audits/app-monitorcontrol-MonitorControl.md",
            reason: "The audited appcast has no beta-tagged items; the preference is ready for a future feed change only."),
        Gap(
            bundleID: "com.coconut-flavour.coconutBattery", trackID: "beta",
            auditDocument: "docs/app-audits/com-coconut-flavour-coconutBattery.md",
            reason: "The audited beta mapping has no beta-tagged items. A live testing-tagged item was observed; its mapping to installed beta preferences has not been established."),
        Gap(
            bundleID: "com.dinoki.osaurus", trackID: "beta",
            auditDocument: "docs/app-audits/com-dinoki-osaurus.md",
            reason: "A live feed beta item was observed after the audit, but its mapping to installed beta copies/preferences has not been established; only the audited release track is catalogued."),
    ] + rogueAmoebaStable.map {
        Gap(bundleID: $0.id, trackID: "test-releases", auditDocument: rogueAmoebaAudit,
            reason: "The vendor's stable appcast has no test-release items and no verified public test feed is mapped to installed copies.")
    }

    /// Sparkle identities whose complete public EdDSA key was not available in
    /// the matching installed app plist or the linked published audit. A missing
    /// value stays nil in `Source.sparkle`; these records make that limitation
    /// explicit for archive-verification consumers.
    static let unavailablePublicKeys: [PublicKeyGap] = [
        PublicKeyGap(bundleID: "com.macpaw.zh.CleanMyMac4",
                     auditDocument: "docs/app-audits/com-macpaw-zh-CleanMyMac4.md",
                     reason: "The 4.15.14 bundle has no SUPublicEDKey. The current signed feed archive check remains separate."),
        PublicKeyGap(bundleID: "com.anthropic.aibo.macOS",
                     auditDocument: "docs/app-audits/com-anthropic-aibo-macOS.md",
                     reason: "The 1.261210 bundle has no SUPublicEDKey and the ZIP enclosure has no EdDSA signature. The app is Developer ID signed."),
        PublicKeyGap(bundleID: "com.yinxiang.Mac",
                     auditDocument: "docs/app-audits/com-yinxiang-mac.md",
                     reason: "The stable 9.8.8 bundle declares only SUPublicDSAKeyFile. Its feed supplies legacy DSA signatures, not Ed25519."),
        PublicKeyGap(bundleID: "com.lujjjh.LinearMouse",
                     auditDocument: "docs/app-audits/com-lujjjh-LinearMouse.md",
                     reason: "The verified stable and beta bundles have no SUPublicEDKey. Installation checks the code signature, Team ID and bundle ID."),
        PublicKeyGap(bundleID: "com.finetuneapp.FineTune",
                     auditDocument: "docs/app-audits/com-finetuneapp-FineTune.md",
                     reason: "The original FineTune DMG predates Sparkle and ships no SUPublicEDKey. Current copies carry the recorded Ed25519 key."),
        PublicKeyGap(bundleID: "org.sveinbjorn.Sloth",
                     auditDocument: "docs/app-audits/org-sveinbjorn-Sloth.md",
                     reason: "The Sloth 1.7 and 2.9 packages have no SUPublicEDKey."),
        PublicKeyGap(bundleID: "com.krill.CodeRunner",
                     auditDocument: "docs/app-audits/com-krill-CodeRunner.md",
                     reason: "The direct 2.3 and 3.1 ZIPs declare the same feed as 4.6 but have no SUPublicEDKey."),
        PublicKeyGap(bundleID: "de.codingmonkeys.SubEthaEdit.MacFULL",
                     auditDocument: "docs/app-audits/de-codingmonkeys-SubEthaEdit-MacFULL.md",
                     reason: "The direct 5.2.4 build has no SUPublicEDKey. Its appcast supplies a DSA signature only."),
        PublicKeyGap(bundleID: "org.Petrichor",
                     auditDocument: "docs/app-audits/org-Petrichor.md",
                     reason: "The 1.0.0-beta-2 package predates Sparkle and ships no SUPublicEDKey. The current group is verified against its audited key."),
        PublicKeyGap(bundleID: "com.mowglii.ItsycalApp",
                     auditDocument: "docs/app-audits/com-mowglii-ItsycalApp.md",
                     reason: "The 0.13.1 bundle with the retired Apple Silicon feed has no SUPublicEDKey."),
        PublicKeyGap(bundleID: "li.zihua.medis2",
                     auditDocument: "docs/app-audits/li-zihua-medis2.md",
                     reason: "The direct 2.15.1 bundle declares the feed but has no EdDSA key. The key in 2.16.1 only covers newer copies."),
        PublicKeyGap(bundleID: "com.crisp.app",
                     auditDocument: "docs/app-audits/com-crisp-app.md",
                     reason: "The 1.4.1 package predates Sparkle and ships no SUPublicEDKey. The current group is verified against its audited key."),
        PublicKeyGap(bundleID: "br.com.damascenorafael.reminders-menubar",
                     auditDocument: "docs/app-audits/br-com-damascenorafael-reminders-menubar.md",
                     reason: "The 1.25.0 package predates Sparkle and ships no SUPublicEDKey. The current group is verified against its audited key."),
        PublicKeyGap(bundleID: "com.apptorium.SideNotes-paddle",
                     auditDocument: "docs/app-audits/com-apptorium-SideNotes-paddle.md",
                     reason: "The 1.6.5 and 1.6.6 direct ZIPs have no SUPublicEDKey."),
        PublicKeyGap(bundleID: "org.sbarex.SourceCodeSyntaxHighlight",
                     auditDocument: "docs/app-audits/org-sbarex-SourceCodeSyntaxHighlight.md",
                     reason: "The early 1.0 bundle has neither Sparkle nor an embedded key. The supplemental feed supports detection. Archive inspection observes the current Developer ID identity."),
        PublicKeyGap(bundleID: "org.hammerspoon.Hammerspoon",
                     auditDocument: "docs/app-audits/org-hammerspoon-Hammerspoon.md",
                     reason: "Verified Hammerspoon v1 bundles carry no SUPublicEDKey. The Sparkle ZIP uses code-signature, Team ID and bundle ID checks."),
        PublicKeyGap(bundleID: "org.m0k.transmission", auditDocument: transmissionAudit,
                     reason: "The legacy stable and published beta copies use DSA and carry no SUPublicEDKey. Developer ID and Team identity verification still apply."),
        PublicKeyGap(bundleID: "com.literatureandlatte.scapple",
                     auditDocument: "docs/app-audits/com-literatureandlatte-scapple.md",
                     reason: "The verified 1.4.2 bundle uses legacy DSA and carries no SUPublicEDKey."),
        PublicKeyGap(bundleID: "com.panic.Transmit",
                     auditDocument: "docs/app-audits/com-panic-Transmit.md",
                     reason: "The verified Transmit 5 ZIP bundles carry no SUPublicEDKey. Panic's enclosure requires validating the app's code signature."),
        PublicKeyGap(bundleID: "com.fournova.Tower3",
                     auditDocument: "docs/app-audits/com-fournova-Tower3.md",
                     reason: "The verified bundles have no SUPublicEDKey. Installation checks the Developer ID seal, Team ID, bundle ID and offered build."),
        PublicKeyGap(bundleID: "com.flyingmeat.Acorn8",
                     auditDocument: "docs/app-audits/com-flyingmeat-Acorn8.md",
                     reason: "The verified stable and test release archives use a legacy DSA key and carry no SUPublicEDKey."),
        PublicKeyGap(bundleID: "com.MagicQuit",
                     auditDocument: "docs/app-audits/com-MagicQuit.md",
                     reason: "The legacy 1.4 DMG predates Sparkle and ships no SUPublicEDKey. The 2.0 ZIP matches the independently recorded Ed25519 key."),
        PublicKeyGap(bundleID: "com.lemonmojo.RoyalTSX.App",
                     auditDocument: "docs/app-audits/com-lemonmojo-RoyalTSX-App.md",
                     reason: "Royal TSX v6 uses legacy DSA only. The v26 beta has a separately recorded Ed25519 key."),
        PublicKeyGap(bundleID: "com.rogueamoeba.audiohijack",
                     auditDocument: "docs/app-audits/com-rogueamoeba-audiohijack.md",
                     reason: "Both verified direct bundles have no SUPublicEDKey. The Sparkle install uses the Developer ID and Team ID checks."),
        PublicKeyGap(bundleID: "ai.openclaw.mac", auditDocument: "docs/app-audits/ai-openclaw-mac.md",
                     reason: "No matching installed copy or full public key in the linked audit was available from the permitted sources."),
        PublicKeyGap(bundleID: "ai.perplexity.macv3", auditDocument: "docs/app-audits/ai-perplexity-macv3.md",
                     reason: "No matching installed copy or full public key in the linked audit was available from the permitted sources."),
        PublicKeyGap(bundleID: "app.codeedit.CodeEdit", auditDocument: "docs/app-audits/app-codeedit-CodeEdit.md",
                     reason: "The audit establishes that the bundle has a public key but does not publish its full value; no matching installed copy was available."),
        PublicKeyGap(bundleID: "app.supabit.supacode", auditDocument: "docs/app-audits/app-supabit-supacode.md",
                     reason: "The audit states that the bundle has no SUPublicEDKey; its installer path uses code-signature and Team checks."),
        PublicKeyGap(bundleID: "app.trellisui.trelliswm", auditDocument: "docs/app-audits/app-trellisui-trelliswm.md",
                     reason: "The audit establishes that the bundle has a public key but does not publish its full value; no matching installed copy was available."),
        PublicKeyGap(bundleID: "com.JH.RuntimeViewer", auditDocument: "docs/app-audits/com-JH-RuntimeViewer.md",
                     reason: "The audit establishes that current bundles have a public key but does not publish its full value; no matching installed copy was available."),
        PublicKeyGap(bundleID: "com.coconut-flavour.coconutBattery", auditDocument: "docs/app-audits/com-coconut-flavour-coconutBattery.md",
                     reason: "The audit establishes that the bundle has a public key but does not publish its full value; no matching installed copy was available."),
        PublicKeyGap(bundleID: "com.daisydiskapp.DaisyDiskStandAlone", auditDocument: "docs/app-audits/com-daisydiskapp-DaisyDiskStandAlone.md",
                     reason: "The audit states that the bundle has no SUPublicEDKey and uses legacy DSA only; no matching installed copy was available."),
        PublicKeyGap(bundleID: "com.dinoki.osaurus", auditDocument: "docs/app-audits/com-dinoki-osaurus.md",
                     reason: "No matching installed copy or full public key in the linked audit was available from the permitted sources."),
        PublicKeyGap(bundleID: "com.github.CopilotForXcode", auditDocument: "docs/app-audits/com-github-CopilotForXcode.md",
                     reason: "No matching installed copy or full public key in the linked audit was available from the permitted sources."),
        PublicKeyGap(bundleID: "com.goodsnooze.MacWhisper", auditDocument: "docs/app-audits/com-goodsnooze-MacWhisper.md",
                     reason: "No matching installed copy or full public key in the linked audit was available from the permitted sources."),
        PublicKeyGap(bundleID: "com.luckymarmot.Paw", auditDocument: "docs/app-audits/com-luckymarmot-Paw.md",
                     reason: "The legacy-dsa group (verified Paw 3.4.0 and RapidAPI 4.5.2) has no SUPublicEDKey; code-signature and Team checks still apply. Current copies have the separately recorded Ed25519 key."),
        PublicKeyGap(bundleID: "com.prakashjoshipax.VoiceInk", auditDocument: "docs/app-audits/com-prakashjoshipax-VoiceInk.md",
                     reason: "No matching installed copy or full public key in the linked audit was available from the permitted sources."),
        PublicKeyGap(bundleID: "com.robinebers.openusage", auditDocument: "docs/app-audits/com-robinebers-openusage.md",
                     reason: "The audit establishes that the bundle has a public key but does not publish its full value; no matching installed copy was available."),
        PublicKeyGap(bundleID: "com.steipete.codexbar", auditDocument: "docs/app-audits/com-steipete-codexbar.md",
                     reason: "No matching installed copy or full public key in the linked audit was available from the permitted sources."),
        PublicKeyGap(bundleID: "com.superoutman.ShiftBar.prototype", auditDocument: "docs/app-audits/com-superoutman-ShiftBar-prototype.md",
                     reason: "The audit confirms signed feed items but does not publish the full public key; no matching installed copy was available."),
        PublicKeyGap(bundleID: "com.tddworks.claudebar", auditDocument: "docs/app-audits/com-tddworks-claudebar.md",
                     reason: "No matching installed copy or full public key in the linked audit was available from the permitted sources."),
        PublicKeyGap(bundleID: "com.typewhisper.mac", auditDocument: "docs/app-audits/com-typewhisper-mac.md",
                     reason: "No matching installed copy or full public key in the linked audit was available from the permitted sources."),
        PublicKeyGap(bundleID: "com.vivaldi.Vivaldi", auditDocument: "docs/app-audits/com-vivaldi-Vivaldi.md",
                     reason: "The audit establishes that the bundle has a public key but does not publish its full value; no matching installed copy was available."),
        PublicKeyGap(bundleID: "com.vivaldi.Vivaldi.snapshot", auditDocument: "docs/app-audits/com-vivaldi-Vivaldi.md",
                     reason: "The audit establishes that the Snapshot bundle has a public key but does not publish its full value; no matching installed copy was available."),
        PublicKeyGap(bundleID: "com.xx.seedmux", auditDocument: "docs/app-audits/com-xx-seedmux.md",
                     reason: "The audit establishes that the bundle has a public key but does not publish its full value; no matching installed copy was available."),
        PublicKeyGap(bundleID: "company.thebrowser.Browser", auditDocument: "docs/app-audits/company-thebrowser-Browser.md",
                     reason: "The audit establishes that the bundle has a public key but does not publish its full value; no matching installed copy was available."),
        PublicKeyGap(bundleID: "org.cindori.Sensei", auditDocument: "docs/app-audits/org-cindori-Sensei.md",
                     reason: "The audit establishes that the bundle has a public key but does not publish its full value; no matching installed copy was available."),
        PublicKeyGap(bundleID: "com.kiwicanopy.kiwidesk",
                     auditDocument: "docs/app-audits/com-kiwicanopy-kiwidesk.md",
                     reason: "The 0.9.0 bundle has no SUPublicEDKey. The current copy retains its own key."),
        PublicKeyGap(bundleID: "com.peetzweg.opensidecar.mac",
                     auditDocument: "docs/app-audits/com-peetzweg-opensidecar-mac.md",
                     reason: "The OpenSidecar 1.0 bundle has no SUPublicEDKey. The current copy retains its own key."),
        PublicKeyGap(bundleID: "com.clipy-app.Clipy",
                     auditDocument: "docs/app-audits/com-clipy-app-Clipy.md",
                     reason: "The 1.2.1 bundle has no SUPublicEDKey. The current copy retains its own key."),
        PublicKeyGap(bundleID: "ai.calidalab.SiliconScope",
                     auditDocument: "docs/app-audits/ai-calidalab-SiliconScope.md",
                     reason: "The WhisPlayInfo 1.0.2 bundle has no SUPublicEDKey. The current copy retains its own key."),
        PublicKeyGap(bundleID: "com.masonchen.Tactile",
                     auditDocument: "docs/app-audits/com-masonchen-Tactile.md",
                     reason: "The 1.0 bundle has no SUPublicEDKey. The current copy retains its own key."),
        PublicKeyGap(bundleID: "io.getpurge.app",
                     auditDocument: "docs/app-audits/io-getpurge-app.md",
                     reason: "The 1.0 bundle has no SUPublicEDKey. The current signed feed archive check remains separate."),
        PublicKeyGap(bundleID: "com.portkiller.app",
                     auditDocument: "docs/app-audits/com-portkiller-app.md",
                     reason: "The 1.0.0 bundle has no SUPublicEDKey. The current signed feed archive check remains separate."),
        PublicKeyGap(bundleID: "com.tuguidragos.Peel",
                     auditDocument: "docs/app-audits/com-tuguidragos-Peel.md",
                     reason: "The 1.0.1 bundle has no SUPublicEDKey. The current signed feed archive check remains separate."),
        PublicKeyGap(bundleID: "com.zenangst.Keyboard-Cowboy",
                     auditDocument: "docs/app-audits/com-zenangst-Keyboard-Cowboy.md",
                     reason: "The 0.0.8 bundle has no SUPublicEDKey. The current signed feed archive check remains separate."),
        PublicKeyGap(bundleID: "com.awesomemacapps.capso",
                     auditDocument: "docs/app-audits/com-awesomemacapps-capso.md",
                     reason: "The 0.1.0 bundle has no SUPublicEDKey. The current signed feed archive check remains separate."),
        PublicKeyGap(bundleID: "com.airstat.AirStats",
                     auditDocument: "docs/app-audits/com-airstat-AirStats.md",
                     reason: "The 1.0 bundle has no SUPublicEDKey. The current signed feed archive check remains separate."),
        PublicKeyGap(bundleID: "org.p0deje.Maccy", auditDocument: "docs/app-audits/org-p0deje-Maccy.md",
                     reason: "The matching installed copy's Info.plist has no SUPublicEDKey; the audit records the signature and Team fallback, not an EdDSA key."),
        PublicKeyGap(bundleID: "uk.co.bzwrd.macperfmonitor", auditDocument: "docs/app-audits/uk-co-bzwrd-macperfmonitor.md",
                     reason: "No matching installed copy or full public key in the linked audit was available from the permitted sources."),
    ] + rogueAmoebaStable.map {
        PublicKeyGap(bundleID: $0.id, auditDocument: rogueAmoebaAudit,
                     reason: "The verified direct bundle has no SUPublicEDKey. Installation checks the Developer ID seal, Team ID, bundle ID and offered build.")
    }

    private static func electron(
        _ name: String, _ bundleID: String, _ channel: ReleaseChannel,
        trackID: String? = nil, url: String, channel manifestChannel: String,
        copyGroup: String? = nil, audit: String
    ) -> Entry {
        Entry(
            name: name, bundleID: bundleID, channel: channel,
            trackID: trackID ?? channel.rawValue, copyGroup: copyGroup,
            source: .electron(ElectronUpdateConfig(
                provider: "generic", url: url, owner: nil, repo: nil,
                channel: manifestChannel)),
            usesRecordedSparkleKey: true, signedFeedPublicKey: nil,
            auditDocument: audit)
    }

    private static func sparkle(
        _ name: String, _ bundleID: String, _ channel: ReleaseChannel,
        trackID: String? = nil, feed: String, channelNames: Set<String> = [],
        publicKey: String? = nil, signedFeedPublicKey: String? = nil, copyGroup: String? = nil,
        usesRecordedSparkleKey: Bool = true, audit: String
    ) -> Entry {
        Entry(
            name: name, bundleID: bundleID, channel: channel,
            trackID: trackID ?? channel.rawValue, copyGroup: copyGroup,
            source: .sparkle(
                feed: URL(string: feed)!, publicKey: signedFeedPublicKey ?? publicKey, channelNames: channelNames),
            usesRecordedSparkleKey: usesRecordedSparkleKey, signedFeedPublicKey: signedFeedPublicKey,
            auditDocument: audit)
    }
}
