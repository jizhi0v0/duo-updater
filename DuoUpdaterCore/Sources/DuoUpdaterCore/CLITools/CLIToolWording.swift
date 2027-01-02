import Foundation

/// How a command-line tool's row is worded wherever it is shown: who signs a
/// tool's releases, and why an install has no one-click. The menu-bar app words
/// its rows with these (`CLIToolsModel`, `CLIToolPresentation`) and `duo` its
/// lines, so the two say the same thing about the same copy.
///
/// `String(localized:)` with no bundle reads the main bundle's table: the
/// app's `Localizable.xcstrings` in the app, none in `duo`, which therefore
/// prints the English source.
public enum CLIToolWording {

    public static var scanFolderHelp: String {
        String(localized: "Choose a folder containing apps or supported command-line tools. Tools are found by name directly inside the folder. Renamed copies of fx are also identified by signature and shown for reference only. Choosing an app adds its folder.")
    }

    /// Who signs `kind`'s releases, as `wrongSigner` names them; nil for a tool
    /// whose releases carry no signature to check (bub, a Python package).
    ///
    /// uv's builds from 0.12.12 carry the certificate of "OpenAI OpCo, LLC"
    /// (`UvInstall`); the short reason still names Astral, whose tool it is, and
    /// the detail pane's signature fact says who signed it. rustup is only ever
    /// ad hoc or unsigned — trusted by its published sha256 — and an npm
    /// package by the registry's integrity hash. Boat is only ever ad hoc, and
    /// trusted by its release's `SHA256SUMS`. Codex is signed by OpenAI OpCo, LLC —
    /// the certificate uv's builds carry too, here under its own vendor's name.
    public static func vendor(of kind: CLIToolKind) -> String? {
        switch kind {
        case .claudeCode: return "Anthropic"
        case .fx: return "Vercel"
        case .uv: return "Astral"
        case .junie: return "JetBrains"
        case .codex: return "OpenAI"
        case .antigravityCLI: return "Google"
        case .bun: return "Oven"
        case .opencode, .blood: return "Anomaly"
        case .cursorAgent: return "Anysphere"
        case .amp: return "Amp Frontier"
        case .deno: return "Deno Land"
        case .mise: return "Jeffrey Dickey"
        case .nospeaker: return "Spoken Systems"
        case .bub, .rust, .npm, .boat, .vitePlus, .herdr, .luvus, .lorca, .zoxide, .nvm, .atuin, .ghcup, .flyctl, .helm, .starship,
             .obelus, .biome, .terminalMac, .leaf, .fixStorage, .multica, .kido, .nui, .graff, .nano, .geminiAPI, .lore, .douyinOpenCLI, .imgCLI, .pnpm, .yarn: return nil
        // A managed row's signer is its manager's (`ManagerDescriptor.signer`),
        // read from the status in `reason(_:of status:)`.
        case .managed: return nil
        }
    }

    /// What a pinned package's row says (`CLIToolState.pinned`): the specifier
    /// that holds it and whose list it is in. nil for any other status.
    public static func pinned(_ status: CLIToolStatus) -> String? {
        guard status.state == .pinned else { return nil }
        switch status.detail {
        case .npm(let package):
            guard let specifier = package.install.specifier else { return nil }
            let manager = status.kind.displayName
            return String(localized: "Pinned to \(specifier) in \(manager)’s global packages, so it doesn’t follow new releases")
        case .managed(let item):
            // An exact request in the manager's config (`ManagedItem.Request`).
            guard let request = item.request, request.kind == .exact else { return nil }
            let manager = item.descriptor.displayName
            return String(localized: "Pinned to \(request.spelled) in \(manager)’s config, so it doesn’t follow new releases")
        default:
            return nil
        }
    }

    /// Why an install has no one-click, in the user's terms rather than the gate's.
    public static func reason(_ withheld: CLIToolWithheld, of kind: CLIToolKind) -> String {
        let tool = kind.displayName
        switch withheld {
        case .autoUpdateOff:
            return String(localized: "Auto-update is off in \(tool)’s settings")
        case .updatesDisabled:
            return String(localized: "Updates are turned off in \(tool)’s settings")
        case .busy:
            return String(localized: "\(tool) is already being updated")
        case .versionMismatch:
            return String(localized: "Can’t confirm which version is installed")
        case .unsupportedInstaller:
            return String(localized: "No one-click update for this kind of install")
        case .ownUpgrade:
            return String(localized: "\(tool) has its own upgrade command")
        case .noOwnNpm:
            return String(localized: "Can’t tell which npm installed it")
        case .updaterMissing:
            // Today only bub's: `bub update` runs uv, which the GUI may not find.
            return kind == .bub
                ? String(localized: "bub updates with uv, and uv wasn’t found")
                : String(localized: "The program that updates it wasn’t found")
        case .broken:
            return String(localized: "An install is broken")
        case .channelUnsigned:
            guard let vendor = vendor(of: kind) else {
                return String(localized: "Builds on this channel aren’t signed by its developer")
            }
            return String(localized: "Builds on this channel aren’t signed by \(vendor)")
        case .unverified:
            switch kind {
            case .rust:
                // The rustup row's; a toolchain's is worded from its status.
                return String(localized: "Not a published rustup build")
            case .npm, .pnpm, .yarn:
                // What is run is the prefix's node: trusted when the Node.js
                // Foundation signed it or a Homebrew keg installed it
                // (`NpmRuntime.nodeIsTrusted`). A quarantined one is worded from
                // its status.
                return String(localized: "Its node is neither Node.js’s nor Homebrew’s")
            default:
                guard let vendor = vendor(of: kind) else {
                    return String(localized: "Not the build its developer published")
                }
                return String(localized: "Not the build \(vendor) published")
            }
        case .runtimeTooOld:
            return String(localized: "Needs a newer Node")
        case .limitedRollout:
            return String(localized: "This update isn’t available to everyone yet")
        case .staged:
            return String(localized: "\(tool) installs its downloaded update at its next launch")
        case .projectIncomplete:
            return String(localized: "\(tool)’s project doesn’t list \(tool)")
        case .wrongSigner:
            guard let vendor = vendor(of: kind) else {
                return String(localized: "Not signed by its developer")
            }
            return String(localized: "Not signed by \(vendor)")
        case .versionUnreadable:
            return String(localized: "Couldn’t read the installed version")
        case .channelUnreadable:
            return String(localized: "Couldn’t reach \(tool)’s release channel")
        case .rateLimited:
            // The popover banner's own title: the same problem, the same words.
            return String(localized: "Hitting GitHub’s rate limit")
        }
    }

    static var graffCompanionUpdate: String {
        String(localized: "Use CodeGraff’s updater to update graff and nanocua together.")
    }

    /// Why `status` has no one-click, with what its own tool's payload adds: the
    /// version Junie staged, the Node a newer npm release needs, which row of the
    /// Rust group, where an npm package came from. Every other case is the
    /// tool-wide wording above.
    public static func reason(_ withheld: CLIToolWithheld, of status: CLIToolStatus) -> String {
        let quarantined = String(localized: "Quarantined, so not run")
        switch (withheld, status.detail) {
        case (.unsupportedInstaller, .fx(let install)) where install.problem == .identityConflict:
            return String(localized: "Product identities disagree.")
        case (.unsupportedInstaller, .fx(let install)) where install.problem == .identityUnavailable:
            return String(localized: "Couldn’t verify this copy")
        case (.unsupportedInstaller, .fx(let install)) where install.origin == .identified:
            return String(localized: "Identified by the fx signature. This copy is shown for reference only.")
        case (.unsupportedInstaller, .zigRelease(let install)) where install.hasCompanion:
            return graffCompanionUpdate
        case (.staged, .junie(let junie)):
            if let pending = junie.pendingUpdate {
                return String(localized: "Junie installs the downloaded \(pending) at its next launch")
            }
        case (.runtimeTooOld, .npm(let package)):
            if let gap = package.gap { return requirement(gap, of: "\(package.install.name) \(gap.version)") }
        case (.unverified, .rust(let item)):
            switch item.kind {
            // A rustup whose hash did match carries its version: only the
            // quarantine flag held it back (`RustCheck.rustupStatus`).
            case .rustup where item.version != nil: return quarantined
            case .rustup: break
            // Its rustup matched nothing published, is broken or quarantined —
            // the rustup row says which.
            case .toolchain: return String(localized: "Its rustup isn’t verified")
            }
        // A package of pnpm's or Yarn's global install (`NpmCheck.globalGate`).
        case (.unverified, .npm(let package)) where package.install.global?.manager?.source == .standalone:
            let pnpm = "pnpm"
            return String(localized: "\(pnpm)’s standalone binary isn’t signed by its developer, so it isn’t run")
        case (.updaterMissing, .npm(let package)) where package.install.global != nil:
            return String(localized: "No \(status.kind.displayName) found that can update it")
        case (.busy, .npm(let package)) where package.install.global != nil:
            return String(localized: "\(status.kind.displayName) is already changing its global packages")
        case (.versionUnreadable, .npm(let package)) where package.install.global != nil && package.install.runtime.node == nil:
            return String(localized: "No node found to check its engines against")
        // A package of bun's global install: bun installs it, and its node is the
        // one found on disk (`NpmCheck.bunGate`).
        case (.unverified, .npm(let package)) where package.install.bun?.quarantined == true:
            return String(localized: "Its bun is quarantined, so not run")
        case (.wrongSigner, .npm(let package)) where package.install.bun != nil:
            let vendor = "Oven"
            return String(localized: "Its bun isn’t signed by \(vendor)")
        case (.versionUnreadable, .npm(let package)) where package.install.bun != nil && package.install.runtime.node == nil:
            return String(localized: "No node found to check its engines against")
        case (.busy, .npm(let package)) where package.install.bun != nil:
            return String(localized: "bun is already changing its global packages")
        case (.unverified, .npm(let package)) where package.install.runtime.nodeQuarantined:
            return String(localized: "Its node is quarantined, so not run")
        case (.wrongSigner, .npm):
            return String(localized: "Its node isn’t signed by the Node.js Foundation")
        case (.versionUnreadable, .uv(let uv)) where uv.quarantined:
            return quarantined
        case (.unverified, .boat(let boat)) where boat.quarantined:
            return quarantined
        case (.unverified, .herdr(let herdr)) where herdr.quarantined:
            return quarantined
        case (.unverified, .codex(let codex)) where codex.quarantined:
            return quarantined
        case (.unverified, .antigravityCLI(let agy)) where agy.quarantined:
            return quarantined
        case (.unverified, .bun(let bun)) where bun.quarantined:
            return quarantined
        case (.unverified, .luvus(let luvus)) where luvus.quarantined:
            return quarantined
        case (.unverified, .lorca(let lorca)) where lorca.quarantined:
            return quarantined
        case (.unverified, .atuin(let atuin)) where atuin.quarantined:
            return quarantined
        case (.unverified, .ghcup(let ghcup)) where ghcup.quarantined:
            return quarantined
        case (.autoUpdateOff, .atuin):
            // Atuin's `update_check = false`: its background check only ever
            // tells the user, so the check is what was turned off.
            return String(localized: "Atuin’s update check is off in its config")
        case (.unverified, .flyctl(let flyctl)) where flyctl.quarantined:
            return quarantined
        case (.unverified, .helm(let helm)) where helm.quarantined:
            return quarantined
        case (.unverified, .starship(let starship)) where starship.quarantined:
            return quarantined
        case (.unverified, .deno(let deno)) where deno.quarantined:
            return quarantined
        case (.unverified, .mise(let mise)) where mise.quarantined:
            return quarantined
        case (.unsupportedInstaller, .bun):
            // A canary: `bun upgrade` installs the newest canary, with no version.
            return String(localized: "A canary build, which has no version to compare")
        // Which part of Codex's standalone install is missing, rather than "An
        // install is broken": seen on 2026-10-06, `current` was a directory left
        // by a removed Codex.app, and the codex on PATH was Homebrew's, unharmed.
        case (.broken, .codex(let codex)) where codex.problem == .noCurrent:
            return String(localized: "Its standalone install has no current release")
        case (.broken, .codex(let codex)) where codex.problem == .binaryMissing:
            let version = codex.version ?? "?"
            return String(localized: "Codex \(version) is missing its program file")
        case (.autoUpdateOff, .codex):
            // Codex has no auto-update to turn off: its `check_for_update_on_startup`
            // is the prompt, set false "only if your Codex updates are centrally managed".
            return String(localized: "Codex’s update check is off in its config")
        case (.autoUpdateOff, .herdr):
            // herdr's `version_check = false`: its background check only ever
            // tells the user, so the check is what was turned off.
            return String(localized: "Herdr’s update check is off in its config")
        case (.updaterMissing, .rust):
            return String(localized: "No rustup in ~/.cargo/bin")
        case (.autoUpdateOff, .rust):
            // Only the rustup row: its `auto_self_update`.
            let rustup = "rustup"
            return String(localized: "Auto-update is off in \(rustup)’s settings")
        case (.autoUpdateOff, .npm(let package)):
            // openclaw's own `update.auto.enabled`.
            return String(localized: "Auto-update is off in \(package.install.name)’s settings")
        case (.busy, .rust):
            // One gate for every Rust row (`RustActivity`).
            return String(localized: "rustup is already running")
        case (.busy, .npm):
            // Attributed by the node running it (`NpmActivity`): any package of
            // the prefix, or the package's own updater, which runs npm too.
            return String(localized: "npm is busy in this prefix")
        case (.unsupportedInstaller, .uv(let uv)):
            switch uv.layout {
            case .link: return String(localized: "A uv tool or pipx link")
            case .unreceipted: return String(localized: "Not the copy uv’s installer recorded")
            case .standalone: break
            }
        case (.unsupportedInstaller, .junie(let junie)):
            // Only `experimental` today: release, eap and nightly have installers.
            if let channel = junie.channel { return String(localized: "The \(channel) channel has no installer") }
        case (.unsupportedInstaller, .npm(let package)):
            return origin(of: package)
        case (.unsupportedInstaller, .boat):
            // Its config's `api_url` names another server than boat.dev.
            return String(localized: "Boat’s config points at another server")
        case (.unsupportedInstaller, .codex):
            // `~/.local/bin/codex` is not the standalone install's launcher.
            let launcher = "~/.local/bin/codex"
            return String(localized: "\(launcher) isn’t this install’s launcher")
        // In `LuvusCheck`'s order: a link elsewhere, a release before the
        // command, a folder only `sudo` could write to.
        case (.unsupportedInstaller, .luvus(let luvus)):
            let command = "luvus update"
            if luvus.problem == .unknownLocation { return String(localized: "A link \(command) won’t replace") }
            if !luvus.hasUpdateCommand { return String(localized: "This version has no \(command)") }
            if !luvus.writable { return String(localized: "Updating it needs administrator rights") }
        // In `LorcaCheck`'s order: a release before the command, a folder it
        // cannot write to.
        case (.unsupportedInstaller, .lorca(let lorca)):
            let command = "lorca update"
            if !lorca.hasUpdateCommand { return String(localized: "This version has no \(command)") }
            if !lorca.writable { return String(localized: "Updating it needs administrator rights") }
        // In `ZoxideCheck`'s order: a link elsewhere (the generic reason), a
        // folder only `sudo` could write to; then a release without a digest.
        case (.unsupportedInstaller, .zoxide(let zoxide)):
            if !zoxide.linked, !zoxide.writable { return String(localized: "Updating it needs administrator rights") }
        case (.unverified, .zoxide):
            return String(localized: "The new release can’t be checked against a published digest")
        case (.unsupportedInstaller, .multica(let install)):
            if !install.linked, !install.quarantined, install.file.links == 1, !install.writable {
                return String(localized: "The Multica executable or installation directory isn’t writable")
            }
        case (.unverified, .multica), (.unverified, .nospeaker):
            return String(localized: "The new release can’t be checked against a published digest")
        case (.busy, .multica):
            return String(localized: "Multica is running")
        case (.busy, .nospeaker):
            return NospeakerProvider.busyMessage
        // In `ObelusCheck`'s order, as zoxide's.
        case (.unsupportedInstaller, .obelus(let obelus)):
            if !obelus.linked, !obelus.writable { return String(localized: "Updating it needs administrator rights") }
        case (.unverified, .obelus):
            return String(localized: "The new release can’t be checked against a published digest")
        // In `BiomeCheck`'s order, as zoxide's; a file that is no published
        // build (no version) keeps the generic "not the build" reason.
        case (.unsupportedInstaller, .biome(let biome)):
            if !biome.linked, !biome.writable { return String(localized: "Updating it needs administrator rights") }
        case (.unverified, .biome(let biome)) where biome.version != nil:
            return String(localized: "The new release can’t be checked against a published digest")
        // terminal-mac's installer needs to write the prefix; a layout it would
        // refuse keeps the generic wording, since fixing the folder would not
        // give that copy a click.
        case (.unsupportedInstaller, .terminalMac(let terminalMac))
            where terminalMac.problem == nil && !terminalMac.writable:
            return String(localized: "Updating it needs administrator rights")
        case (.unsupportedInstaller, .atuin(let atuin)) where atuin.problem == nil && !atuin.writable:
            return String(localized: "Updating it needs administrator rights")
        case (.unsupportedInstaller, .ghcup(let ghcup)) where ghcup.problem == nil && !ghcup.writable:
            return String(localized: "Updating it needs administrator rights")
        // A folder only `sudo` could write to: the row offers the vendor's command.
        case (.unsupportedInstaller, .helm(let helm)):
            if helm.problem == nil, !helm.writable { return String(localized: "Updating it needs administrator rights") }
        case (.unsupportedInstaller, .starship(let starship)):
            if starship.problem == nil, !starship.writable {
                return String(localized: "Updating it needs administrator rights")
            }
        // A folder this user cannot write to — only once `DenoCheck` got past the
        // build's channel, which it asks first: an RC, LTS or canary build keeps
        // the generic wording even in a read-only folder, since fixing the folder
        // would not give it a one-click. Likewise `MiseCheck`'s packager marker.
        case (.unsupportedInstaller, .deno(let deno))
            where !deno.writable && !deno.isPrerelease && deno.reported?.channel == "stable":
            return String(localized: "Updating it needs administrator rights")
        case (.unsupportedInstaller, .mise(let mise)) where !mise.writable && mise.selfUpdateDisabledBy == nil:
            return String(localized: "Updating it needs administrator rights")
        // nvm's only copy-command case (`NvmCheck`): a directory this user
        // cannot write to.
        case (.unsupportedInstaller, .nvm(let nvm)) where !nvm.writable:
            return String(localized: "Updating it needs administrator rights")
        // A managed row's wording names its manager, never "Managed tools"
        // (`ManagerDescriptor`); the gates every manager shares are worded once.
        case (.busy, .managed(let item)):
            let manager = item.descriptor.displayName
            return String(localized: "\(manager) is already changing its items")
        case (.wrongSigner, .managed(let item)):
            guard let signer = item.descriptor.signer else {
                return String(localized: "Not signed by its developer")
            }
            return String(localized: "Not signed by \(signer)")
        // Only the quarantine flag held it back: the binary may well be the
        // vendor's (`ManagedRoot.Trust.quarantined`), as for every other kind.
        case (.unverified, .managed(let item)) where item.binaryTrust == .quarantined:
            return quarantined
        // A manager that is a script in a venv (pipx from pip or `uv tool`,
        // D5.2): nothing about it can be checked, which is not the same as
        // another build than its developer's.
        case (.unverified, .managed(let item)) where item.binaryTrust == .untrusted(nil):
            let manager = item.descriptor.displayName
            return String(localized: "\(manager) is a script, with no signature to check")
        case (.unverified, .managed(let item)):
            guard let signer = item.descriptor.signer else {
                return String(localized: "Not the build its developer published")
            }
            return String(localized: "Not the build \(signer) published")
        case (.updaterMissing, .managed(let item)):
            let manager = item.descriptor.displayName
            return String(localized: "\(manager)’s program wasn’t found")
        case (.channelUnreadable, .managed(let item)):
            let manager = item.descriptor.displayName
            return String(localized: "Couldn’t reach \(manager)’s release channel")
        case (.unsupportedInstaller, .managed), (.runtimeTooOld, .managed):
            // The verdict's own reason (`ManagedVerdict.Blocker.note`): a git
            // crate, an editable venv, a request the manager does not report
            // on; the runtime a newer release needs (a crate's `rust_version`
            // above the toolchain's rustc — not Node, which the kind-level
            // wording below assumes).
            if let note = status.note { return note }
        default:
            break
        }
        return reason(withheld, of: status.kind)
    }

    /// Where an npm package that is only reported came from, in `NpmCheck`'s
    /// order. The registry's two answers — no such package, no such version —
    /// leave nothing in the payload apart, and both mean the same thing here.
    private static func origin(of package: NpmPackage) -> String {
        let install = package.install
        if install.linkTarget != nil {
            return String(localized: "Linked to a local folder")
        }
        if let manifest = install.manifestName, manifest != install.name {
            return String(localized: "Installed as an alias of \(manifest)")
        }
        if install.customRegistry != nil {
            return String(localized: "From a registry other than npm’s")
        }
        if case .openclaw(let settings) = install.ownUpdate, settings.effectiveChannel == "dev" {
            return String(localized: "openclaw is on its dev channel")
        }
        return String(localized: "Not a release from the npm registry")
    }

    /// "openclaw 2026.9.7 needs Node ≥ 24.16.0": what a newer npm release asks of
    /// the runtime, `label` naming the release. The lowest Node above the
    /// prefix's when the range has one; else the range as written, or npm's.
    public static func requirement(_ gap: NpmPackage.RuntimeGap, of label: String) -> String {
        if let minimum = gap.minimumNode { return String(localized: "\(label) needs Node ≥ \(minimum)") }
        if let node = gap.node { return String(localized: "\(label) needs Node \(node)") }
        if let npm = gap.npm { return String(localized: "\(label) needs npm \(npm)") }
        return String(localized: "\(label) needs a newer Node")
    }

    /// "The release notes mark breaking changes in 0.13.0": the hint an update
    /// row carries when its notes say so (`CLIToolChangelog.breakingVersions`).
    /// The versions as the notes print them, oldest first.
    public static func breaking(_ versions: [String]) -> String {
        let list = versions.joined(separator: ", ")
        return String(localized: "The release notes mark breaking changes in \(list)")
    }

    /// What a row says while processes started before the tool updated are
    /// still running the old code (`CLIToolUsage.stale`); nil when none are.
    /// Claude Code's processes are its sessions, and its native layout names
    /// the version each one runs.
    public static func stillRunning(_ usage: CLIToolUsage, of kind: CLIToolKind) -> String? {
        let count = usage.stale.count
        guard count > 0 else { return nil }
        let versions = usage.staleVersions
        if kind == .claudeCode {
            if versions.isEmpty || usage.hasUnknownStale {
                return count == 1
                    ? String(localized: "1 open session still runs a copy that has since been replaced")
                    : String(localized: "\(count) open sessions still run a copy that has since been replaced")
            }
            let list = versions.joined(separator: ", ")
            return count == 1
                ? String(localized: "1 open session still runs \(list)")
                : String(localized: "\(count) open sessions still run \(list)")
        }
        if !versions.isEmpty, !usage.hasUnknownStale {
            let list = versions.joined(separator: ", ")
            return count == 1
                ? String(localized: "1 running process still runs \(list)")
                : String(localized: "\(count) running processes still run \(list)")
        }
        return count == 1
            ? String(localized: "1 running process still runs a copy that has since been replaced")
            : String(localized: "\(count) running processes still run a copy that has since been replaced")
    }

    /// One line of `CLIToolUsage.staleByVersion`: "4 sessions on 2.1.299", or
    /// for a copy whose version is not known, `stillRunning`'s own sentence.
    public static func stillRunning(_ count: Int, on version: String?, of kind: CLIToolKind) -> String {
        guard let version else {
            return stillRunning(CLIToolUsage(current: [], stale: (0..<count).map { _ in .init(pid: 0, version: nil) }), of: kind) ?? ""
        }
        if kind == .claudeCode {
            return count == 1 ? String(localized: "1 session on \(version)") : String(localized: "\(count) sessions on \(version)")
        }
        return count == 1 ? String(localized: "1 process on \(version)") : String(localized: "\(count) processes on \(version)")
    }
}
