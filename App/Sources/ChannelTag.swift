import SwiftUI
import AppKit
import DuoUpdaterCore

/// A small chip naming the app's release channel — Beta / Canary / Dev / …
///
/// Shown only for **non-stable** channels. The point is to explain an otherwise
/// confusing version: a beta install legitimately leads the stable feed (or
/// sits on a parallel build number), so without the tag a row like
/// "6.9.1 → 7.1.1" or "ahead of latest" reads as a glitch. The tag says "you're
/// on this channel — that's why." Stable is the default every app is on, so a
/// "STABLE" chip everywhere would be pure noise; we render nothing for it.
struct ChannelTag: View {
    private let name: String?
    private var helpText: LocalizedStringKey?
    var isVisible: Bool { name != nil }

    // A feature preview says nothing about the installed app’s release channel.
    static var remoteBeta: Self { Self(channel: .beta, help: "Beta") }

    init(channel: ReleaseChannel, help: LocalizedStringKey? = nil) {
        helpText = help
        name = channel == .stable ? nil : channel.rawValue
    }

    init(tool: CLIToolStatus) {
        if case .flyctl(let install) = tool.detail, install.followsPrerelease {
            name = install.channel
        } else if case .npm(let package) = tool.detail, let tag = package.tag, tag != "latest" {
            // NpmPick already selected this track, even if its tag now points to a final release.
            name = tag
        } else {
            name = Self.prereleaseName(tool.channel)
        }
    }

    /// CLI providers also report production aliases, numeric maintenance lines
    /// and package-specific dist-tags. Only known prerelease tracks get a chip.
    private static func prereleaseName(_ channel: String?) -> String? {
        switch channel {
        case "alpha", "beta", "rc", "ptb", "dev", "canary", "nightly", "preview",
             "unstable", "next", "eap", "experimental", "edge", "staging":
            channel
        default:
            nil
        }
    }

    /// The width this tag will claim once laid out, for callers that must budget
    /// row space *before* layout happens (the menu row decides between a wide
    /// progress bar and a compact ring by measuring what the name column needs).
    /// Mirrors `body`'s font and padding — the two have to be changed together.
    static func measuredWidth(for channel: ReleaseChannel) -> CGFloat {
        guard channel != .stable else { return 0 }
        let text = channel.rawValue.uppercased()
        let font = NSFont.systemFont(ofSize: 9, weight: .semibold)
        let width = NSAttributedString(
            string: text, attributes: [.font: font, .kern: 0.3]
        ).size().width
        return width + 10   // .padding(.horizontal, 5) on both sides
    }

    var body: some View {
        if let name {
            Text(verbatim: name.uppercased())
                .lineLimit(1)
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.3)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.orange.opacity(0.18)))
                .foregroundStyle(.orange)
                .help(helpText ?? "On the \(name) channel — its version can lead or differ from the stable release.")
        }
    }
}
