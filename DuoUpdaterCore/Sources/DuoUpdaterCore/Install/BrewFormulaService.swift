import Foundation

/// One outdated Homebrew package this surface is responsible for.
///
/// Formulae always are. Casks are the exception rather than the rule: a GUI cask
/// installs a `.app`, which the scanner finds and `HomebrewCaskSource` surfaces as
/// its own row, so folding it in here would double-count it. But **a cask that
/// installs no app** — a CLI (`codex`, `android-platform-tools`), a font, a driver
/// — has no app row and so had no home at all: invisible to the per-app list
/// because there's no bundle to scan, and invisible here because this service used
/// to be `--formula` only. Those are included; see `caskFacts(caskToken:)` for
/// how the line is drawn. Third-party tap casks also stay here: the app source
/// only reads the official homebrew/cask catalog.
///
/// Upgrades stay explicitly scoped either way — `--formula` for formulae, and
/// `--cask <token>` naming exactly the tokens listed here. Never a bare
/// `brew upgrade --cask`, which would reach GUI casks this surface doesn't own
/// (and could `--force` re-adopt a vendor-installed app).
public struct BrewOutdatedFormula: Sendable, Identifiable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        case formula
        case cask
    }

    public var id: String { name }
    public let name: String
    public let installedVersion: String
    public let currentVersion: String
    public var kind: Kind = .formula

    public init(
        name: String, installedVersion: String, currentVersion: String,
        kind: Kind = .formula
    ) {
        self.name = name
        self.installedVersion = installedVersion
        self.currentVersion = currentVersion
        self.kind = kind
    }
}

/// A top-level installed formula (a `brew leaves` entry — one you installed on
/// purpose, not a dependency pulled in for something else), with the newer version
/// available when there is one. Drives the workbench Brew tree, which mirrors the
/// Apps tree by listing everything you manage, not just what's outdated.
///
/// Or an installed cask that puts no app where the scanner looks (`kind ==
/// .cask`, see `BrewFormulaService.caskFacts`): a CLI, a font, a JDK. It has no
/// app row, so this tree is its one home, and it takes the formula rows'
/// version line, Update and Cancel. Third-party GUI casks use the same route,
/// with a tap-qualified name, until the app source supports their tap.
public struct BrewInstalledFormula: Sendable, Identifiable, Equatable {
    public var id: String { key }
    /// What the rows, their runs and the selection are keyed by. A cask's token
    /// can be a formula's name too (`codex` is both), so a cask's is prefixed;
    /// a formula's is its name, as before casks were listed here.
    public var key: String { Self.key(kind: kind, name: name) }
    public static func key(kind: BrewOutdatedFormula.Kind, name: String) -> String {
        kind == .cask ? "cask:\(name)" : name
    }
    /// The name a `key` stands for, as rows and dialogs show it.
    public static func displayName(forKey key: String) -> String {
        key.hasPrefix("cask:") ? String(key.dropFirst("cask:".count)) : key
    }
    public let name: String
    public let installedVersion: String
    /// The version `brew outdated` says is available, or nil when up to date.
    public let availableVersion: String?
    public var hasUpdate: Bool { availableVersion != nil }
    /// Whether Workbench can show the newer version on this package row.
    public var hasListedUpdate: Bool { hasUpdate && missingAppPath == nil }
    /// Set when Homebrew has deprecated or disabled it — see `BrewLifecycle`.
    public var lifecycle: BrewLifecycle? = nil
    /// Set when the keg in use was built from HEAD — see `BrewHeadInstall`.
    public var head: BrewHeadInstall? = nil
    public var kind: BrewOutdatedFormula.Kind = .formula
    /// A cask whose upgrade runs something under sudo (a pkg): DuoUpdater asks
    /// for the administrator password brew's sudo needs (`BrewAskPass`).
    public var needsSudo = false
    /// A cask whose installer has to be run by hand (`installer manual:`).
    /// `brew upgrade` refuses it — "Not upgrading N `installer manual` casks",
    /// and the run fails (Homebrew 7.0.10 `cask/upgrade.rb`) — while `brew
    /// outdated` still lists it, so it shows its update with no Update.
    public var manualInstaller = false
    /// A confirmed missing target of an `app` or `suite` artifact in the installed cask.
    public var missingAppPath: String? = nil
    /// Requirements of the current cask definition returned by Brew. Provenance
    /// remains intact, but an incompatible target has no executable upgrade.
    public var incompatibility: CaskIncompatibility? = nil
    /// Whether DuoUpdater can upgrade it (`brew upgrade`).
    public var canUpgrade: Bool {
        hasUpdate && !manualInstaller && missingAppPath == nil && incompatibility == nil
    }
}

/// Homebrew's verdict that a formula or cask is on its way out: `deprecate!` or
/// `disable!` in its definition, read from `brew info --json=v2 --installed`.
/// Casks carry the same fields and brew treats them the same way
/// (`Cask::Installer#check_deprecate_disable`: deprecated warns, disabled raises).
///
/// The two stages differ in what brew does (Homebrew 7.0.8
/// `FormulaInstaller#prelude_fetch`): a deprecated formula installs and upgrades
/// with a warning; a disabled one refuses both without `--force`, so it gets no more
/// updates. Which stage applies, the reason, the date and the replacement follow
/// brew's own message (`DeprecateDisable.type` / `.message`), including its quirks:
/// a formula flagged both deprecated and disabled — 140 of the 8,645 in the API on
/// 2026-10-08, the ones whose disable date has passed — is *deprecated* to brew, so
/// it still only warns; the replacement is read from the `disable_` fields whenever
/// `disabled` is set; and a missing disable date is the deprecation date plus 12
/// months.
public struct BrewLifecycle: Sendable, Equatable {
    public enum Stage: Sendable, Equatable {
        case deprecated
        case disabled
    }

    public let stage: Stage
    /// One of brew's reason symbols (`unmaintained`, `repo_archived`…) or the free
    /// text a formula gives instead; nil when it gives none.
    public let reason: String?
    /// `yyyy-MM-dd`, past or future; nil when brew has no date for it.
    public let disableDate: String?
    public let replacementFormula: String?
    public let replacementCask: String?

    public init(
        stage: Stage, reason: String?, disableDate: String?,
        replacementFormula: String?, replacementCask: String?
    ) {
        self.stage = stage
        self.reason = reason
        self.disableDate = disableDate
        self.replacementFormula = replacementFormula
        self.replacementCask = replacementCask
    }

    /// What brew suggests installing instead, as it prints it
    /// (`DeprecateDisable.replacement_with_type`); nil when it suggests nothing.
    public var replacementCommand: String? {
        if let f = replacementFormula, f == replacementCask { return "brew install \(f)" }
        if let f = replacementFormula { return "brew install --formula \(f)" }
        if let c = replacementCask { return "brew install --cask \(c)" }
        return nil
    }

    /// The replacement's name, for prose.
    public var replacementName: String? { replacementFormula ?? replacementCask }

    /// From one `formulae` or `casks` entry of `info --json=v2`; nil when brew flags
    /// neither.
    static func parse(_ f: [String: Any]) -> BrewLifecycle? {
        func string(_ key: String) -> String? {
            (f[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        let deprecated = (f["deprecated"] as? Bool) == true
        let disabled = (f["disabled"] as? Bool) == true
        guard deprecated || disabled else { return nil }
        let prefix = disabled ? "disable" : "deprecation"
        return BrewLifecycle(
            stage: deprecated ? .deprecated : .disabled,
            reason: deprecated ? string("deprecation_reason") : string("disable_reason"),
            disableDate: string("disable_date")
                ?? string("deprecation_date").flatMap { addingYear(to: $0) },
            replacementFormula: string("\(prefix)_replacement_formula"),
            replacementCask: string("\(prefix)_replacement_cask"))
    }

    /// `2025-03-17` → `2026-03-17` (`REMOVE_DISABLED_TIME_WINDOW`, 12 months).
    static func addingYear(to day: String) -> String? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard
            let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
            let later = calendar.date(byAdding: .month, value: 12, to: date)
        else { return nil }
        let c = calendar.dateComponents([.year, .month, .day], from: later)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}

/// An installed cask Homebrew has deprecated or disabled (`BrewLifecycle`).
///
/// A cask's app has its own row, from whichever source checks it — not
/// necessarily Homebrew: `HomebrewCaskCatalog` drops disabled casks (#881), so a
/// disabled cask's app is checked by Sparkle or another source, or by none. So the
/// notice goes on whatever row has the app's path, matched on the `target` brew
/// records for each `app` artifact. Workbench gives the notice its own row
/// when neither a package row nor an app row can show it.
public struct BrewCaskLifecycle: Sendable, Identifiable, Equatable {
    public var id: String { token }
    public let token: String
    public let installedVersion: String
    /// Where its `app` artifacts were installed (`/Applications/Foo.app`).
    public let appPaths: [String]
    /// False for a CLI, font or JDK cask — `BrewFormulaService.caskFacts(caskToken:)`,
    /// which also counts a `.pkg` whose install receipts list a `.app` (brew
    /// records no path for it).
    public let installsAnApp: Bool
    public let lifecycle: BrewLifecycle
    let uncheckedPackageID: String?

    public init(
        token: String, installedVersion: String, appPaths: [String],
        installsAnApp: Bool, lifecycle: BrewLifecycle, uncheckedPackageID: String? = nil
    ) {
        self.token = token
        self.installedVersion = installedVersion
        self.appPaths = appPaths
        self.installsAnApp = installsAnApp
        self.lifecycle = lifecycle
        self.uncheckedPackageID = uncheckedPackageID
    }

    public func matchesUncheckedPackage(_ package: BrewUncheckedPackage) -> Bool {
        uncheckedPackageID == package.id && installedVersion == package.installedVersion
    }

    public static func standaloneWarnings(
        _ warnings: [Self], packageRows: [BrewInstalledFormula],
        uncheckedRows: [BrewUncheckedPackage], appPaths: Set<String>
    ) -> [Self] {
        let packageTokens = Set(packageRows.lazy.filter { $0.kind == .cask && $0.lifecycle != nil }
            .map { BrewFormulaService.shortName($0.name) })
        return warnings.filter { warning in
            !packageTokens.contains(warning.token) && appPaths.isDisjoint(with: warning.appPaths)
                && !uncheckedRows.contains(where: warning.matchesUncheckedPackage)
        }
    }
}

/// An installed package from a third-party tap that Homebrew did **not** evaluate
/// against that tap — so no read in this service can say whether it's outdated.
///
/// Since Homebrew 6.0.0 brew refuses to load formulae/casks from taps the user
/// hasn't trusted (https://docs.brew.sh/Tap-Trust), and its listing commands skip
/// them without a word. Measured 2026-09-13 on Homebrew 7.0.0, tap `oven-sh/bun`
/// untrusted, bun 1.3.14 installed, the tap at 1.4.2: `brew leaves`,
/// `brew outdated --formula --json=v2` and `brew info --json=v2 --installed` all
/// exited 0 with bun simply absent (`Formula.installed` rescues every load error),
/// while `brew list --formula --full-name` still printed `oven-sh/bun/bun`.
/// Casks fail differently (same day, an app-less fixture cask in an untrusted local
/// tap, installed 1.0, tap at 2.0): `outdated --cask` omits it, but `info --installed`
/// still lists it — loaded from the copy stored in the Caskroom at install time, with
/// `tap: null` (every other installed cask had a tap), the INSTALLED version and
/// `outdated: false`. `list --cask --full-name` loads the same copy, so it prints the
/// bare token; only the Caskroom install receipt still names the tap.
///
/// Without this type both shapes read as "nothing to do": the formula has no row at
/// all, the cask has no update.
///
/// A third shape lands here too: a homebrew/core formula **moved to a cask**. Seen
/// 2026-10-08 with azure-cli, whose formula homebrew/core deleted on 2026-10-07
/// (Homebrew/homebrew-core#315699) in favour of a same-named cask. The installed
/// keg doesn't vanish from brew's listings, it does the opposite: brew loads it
/// from the copy stored in the keg (`.brew/azure-cli.rb`), so `brew leaves` and
/// `info --installed` still list it, and `brew outdated` compares the keg with
/// itself — azure-cli 2.90.0 read as up to date while the cask was at 2.91.0.
/// `brew update` does migrate it, but only once (the run that first sees the
/// formula gone) and, with the API in use, only by printing the commands
/// (Homebrew 7.0.8 `update_report/reporter.rb#migrate_tap_migration`); after
/// that only `brew doctor`'s "Some installed kegs have no formulae!" mentions it.
public struct BrewUncheckedPackage: Sendable, Identifiable, Equatable {
    public enum Reason: Sendable, Equatable {
        /// `brew tap-info` reports the tap as not trusted.
        case tapNotTrusted
        /// Brew didn't read it from its tap for some other reason (the tap is
        /// trusted or gone, the definition is broken…). Not narrowed further — we
        /// only know brew's verdict, not its exception.
        case unreadable
        /// A homebrew/core formula no longer in homebrew/core, with a cask of the
        /// same name — see the type's doc. Only ever a `.formula`.
        case movedToCask
        /// A homebrew/core formula homebrew/core renamed, still installed under the
        /// old name. Unlike the other shapes this one breaks every formula's check:
        /// until `brew migrate` runs, `brew outdated --formula --json=v2` exits 1
        /// ("alloy was renamed to alloy-analyzer and needs to be migrated"), while
        /// the plain `brew outdated` exits 0 — measured 2026-10-08, Homebrew 7.0.8,
        /// a keg left under the old name. A `brew update` that brings any change
        /// migrates it (`migrate_formula_rename` walks every installed formula,
        /// Homebrew 7.0.8 `update-report.rb`), so this lasts until such an update
        /// runs — or past it, when that migration fails.
        case renamed(to: String)
        /// A homebrew/core formula homebrew/core no longer has, with no same-named
        /// cask and no rename: brew loads it from the keg's copy, as with
        /// `.movedToCask`, and `brew doctor` is the only command that says so.
        case removed
    }

    public var id: String { "\(kind.rawValue):\(fullName)" }
    /// Tap-qualified: `oven-sh/bun/bun`. Bare only for a cask whose install receipt
    /// names no tap.
    public let fullName: String
    public let kind: BrewOutdatedFormula.Kind
    public let installedVersion: String
    public let reason: Reason

    public init(
        fullName: String, kind: BrewOutdatedFormula.Kind,
        installedVersion: String, reason: Reason
    ) {
        self.fullName = fullName
        self.kind = kind
        self.installedVersion = installedVersion
        self.reason = reason
    }

    /// `bun` for `oven-sh/bun/bun`.
    public var name: String { BrewFormulaService.shortName(fullName) }
    /// `oven-sh/bun` for `oven-sh/bun/bun`; nil when `fullName` is bare.
    public var tap: String? {
        let parts = fullName.split(separator: "/")
        return parts.count == 3 ? parts.prefix(2).joined(separator: "/") : nil
    }

    /// The command that grants trust to exactly this package — the narrowest grant,
    /// which is what Homebrew's docs recommend. Shown for the user to run; this app
    /// never runs it, trusting a tap is the user's security decision.
    public var trustCommand: String { "brew trust --\(kind.rawValue) \(fullName)" }

    /// Swaps a `.movedToCask` formula for its cask: the two commands `brew update`
    /// prints for this migration, in one line. Uninstall first — the cask links the
    /// same executables, and while the formula's are linked its install doesn't
    /// fail, it quietly leaves them: `Symlinked#link_action` answers `:skip_formula`
    /// for a target a formula owns, brew warns "…from formula azure-cli; skipping
    /// link." and the install succeeds with `az` still the formula's (Homebrew 7.0.8
    /// `cask/artifact/symlinked.rb`). Shown for the user to run, like `trustCommand`.
    public var migrateCommand: String {
        "brew uninstall --formula --force \(name) && brew install --cask \(name)"
    }

    /// The command that resolves this package's reason, when there is one to give.
    public var fixCommand: String? {
        switch reason {
        case .tapNotTrusted: trustCommand
        case .movedToCask: migrateCommand
        case .renamed: "brew migrate \(name)"
        case .unreadable, .removed: nil
        }
    }

    /// The `brew leaves` entry this package stands for, when it has one: brew loads
    /// these from their keg (or, renamed, under the new name), so they're leaves
    /// that read as up to date. Their row in the formula tree gives way to this one.
    public var leafName: String? {
        switch reason {
        case .movedToCask, .removed: name
        case .renamed(let newName): newName
        case .tapNotTrusted, .unreadable: nil
        }
    }
}

/// Reads outdated Homebrew formulae and runs a formula-only `brew upgrade`.
///
/// Detection reads the *local* tap (`brew outdated` does not auto-update), so the
/// count can lag the absolute latest until the user's next `brew update`. That's
/// an acceptable trade for a CLI-tools convenience: no subprocess writes to the
/// user's tap on a mere check, and `brew` itself auto-updates on the actual
/// `brew upgrade` (>24h since last update) — so clicking Upgrade still lands the
/// real latest even if the pre-count was conservative. That is its dry run now
/// (`prefetch`), which runs before the upgrade itself.
public actor BrewFormulaService {

    /// A read-only `brew` invocation, factored out so tests can control timing and
    /// outcomes without spawning a real subprocess or asking the host whether
    /// Homebrew is installed. `nil` means "no brew" (never throws for that case), a
    /// thrown error means the process itself couldn't start (mirrors
    /// `ChildProcess.run` throwing), and a returned tuple is the definite outcome —
    /// the caller propagates a failed command or carries its unavailable flag in
    /// `InstalledReport`, instead of treating it as a successful empty list.
    ///
    /// `HomebrewInstaller.brewPath()` is asked only by the real executor
    /// (`executor(brewPath:)` below, wired in `init()`), not by the read paths
    /// themselves (`outdated()` / `installedLeaves()` / `outdatedCasks()`, and
    /// `uncheckedPackages()` since it landed) — the first three used to each ask it
    /// directly before running the subprocess, which
    /// would leave a fake executor unable to answer "no brew" on its own and would
    /// leave a test for "did the two reads overlap" quietly asking the real host
    /// underneath its own fixture. See CLAUDE.md "测试不能问宿主".
    typealias Executor = @Sendable ([String]) async throws -> (status: Int32, stdout: Data)?

    /// The tap a cask's Caskroom install receipt records (`source.tap`), or nil.
    /// A seam for the same reason as `Executor`: the real one reads the disk.
    typealias CaskReceiptTap = @Sendable (_ token: String) -> String?
    /// `caskFacts(caskToken:)`, injectable for the same reason.
    typealias CaskFactsReader = @Sendable (
        _ token: String, _ appTargets: [String]?, _ extraFolders: [String]
    ) async -> CaskFacts

    private let executor: Executor
    private let caskReceiptTap: CaskReceiptTap
    private let caskFacts: CaskFactsReader
    /// Where `run` finds brew for the upgrades and `brew update`. A seam for the
    /// same reason as `Executor`: a test hands in a script, never the host's brew.
    private let brewPath: @Sendable () -> String?
    /// Which ancestor of an askpass is brew's sudo (`BrewAskPass`). A seam so
    /// a test can stand a program in for sudo, which it can't run.
    private let askpassIsSudo: BrewAskPass.IsSudo

    public init() {
        self.init(brewPath: HomebrewInstaller.brewPath)
    }

    private init(brewPath: @escaping @Sendable () -> String?, caskroom: String? = nil, offline: Bool = false) {
        self.executor = Self.executor(brewPath: brewPath, offline: offline)
        self.caskReceiptTap = { token in
            if let caskroom { return Self.realCaskReceiptTap(token, caskroomPaths: [caskroom]) }
            return Self.realCaskReceiptTap(token)
        }
        self.caskFacts = { token, targets, folders in
            let caskroomPaths = caskroom.map { [$0] } ?? brewPath().map {
                [Self.prefix(of: $0) + "/Caskroom"]
            } ?? BrewLocalInventory.defaultCaskroomPaths
            return await Self.caskFacts(caskToken: token, appTargets: targets, extraFolders: folders,
                                        caskroomPaths: caskroomPaths)
        }
        self.brewPath = brewPath
        self.askpassIsSudo = BrewAskPass.isSudo
    }

    /// Test seam — not public, this is a harness detail. `BrewFormulaServiceTests`
    /// injects a fake executor to control timing and outcomes deterministically,
    /// instead of depending on Homebrew being installed and on real wall-clock
    /// subprocess latency.
    init(
        executor: @escaping Executor,
        caskReceiptTap: @escaping CaskReceiptTap = { _ in nil },
        caskFacts: @escaping CaskFactsReader = { _, _, _ in CaskFacts(installsAnApp: false, needsSudo: false) },
        brewPath: @escaping @Sendable () -> String? = { nil },
        askpassIsSudo: @escaping BrewAskPass.IsSudo = BrewAskPass.isSudo
    ) {
        self.executor = executor
        self.caskReceiptTap = caskReceiptTap
        self.caskFacts = caskFacts
        self.brewPath = brewPath
        self.askpassIsSudo = askpassIsSudo
    }

    public enum BrewError: LocalizedError {
        case brewNotFound
        case failed(code: Int32, output: String)
        case malformedOutput(command: String)

        public var errorDescription: String? {
            switch self {
            case .brewNotFound:
                return "Homebrew isn’t installed (no brew found in the usual locations)."
            case .failed(let code, let output):
                return HomebrewInstaller.failureDescription(code: code, output: output)
            case .malformedOutput(let command):
                return "Homebrew returned an unreadable result for \(command)."
            }
        }
    }

    /// True when `brew` is present — used to hide the whole surface on machines
    /// without Homebrew rather than showing an empty/erroring row.
    public static var isAvailable: Bool { HomebrewInstaller.brewPath() != nil }

    /// The installation that supplies the formula inventory and update command.
    public static var selectedPrefix: String? {
        HomebrewInstaller.brewPath().map { prefix(of: $0) }
    }

    /// Bind every command of one inventory read or upgrade to one installation.
    public static func selectedInstallation(offline: Bool = false) -> (prefix: String, service: BrewFormulaService)? {
        guard let path = HomebrewInstaller.brewPath() else { return nil }
        let prefix = Self.prefix(of: path)
        return (prefix, BrewFormulaService(brewPath: { path }, caskroom: prefix + "/Caskroom", offline: offline))
    }

    private static func prefix(of brew: String) -> String {
        URL(fileURLWithPath: brew).deletingLastPathComponent().deletingLastPathComponent().path
    }

    /// Run `brew outdated --formula --json=v2` and parse the outdated formulae.
    /// Returns an empty list (never throws) when brew is absent or nothing is
    /// outdated, so a missing/clean machine simply shows no row.
    public func outdated() async throws -> [BrewOutdatedFormula] {
        // --formula: casks are HomebrewCaskSource's job. --json=v2: stable schema.
        // `HOMEBREW_NO_AUTO_UPDATE=1` (set inside `executor(brewPath:)`) keeps this a pure
        // read of local state — never an implicit `brew update`.
        //
        // The spawn and the wait happen inside `executor`, which awaits the child
        // rather than parking a thread (see `ChildProcess`), so this actor is free
        // while `brew` runs.
        let arguments = ["outdated", "--formula", "--json=v2"]
        guard let output = try await readText(arguments) else { return [] }
        let data = Data(output.utf8)
        guard Self.parsesArray("formulae", in: data) else {
            throw BrewError.malformedOutput(command: arguments.joined(separator: " "))
        }
        return Self.parse(data)
    }

    /// Fast local inventory: top-level installed formulae (`brew leaves`) with their
    /// installed version (`brew list --formula --versions`), but WITHOUT update info —
    /// `availableVersion` is always nil. This is the cheap first phase of a two-phase
    /// load: two quick local reads, no `brew outdated`, so the workbench Brew tree can
    /// paint immediately (the way the Apps tree shows apps before their update checks
    /// land). The caller fills in the update badges afterward by merging in
    /// `outdated()` via `Self.merge(_:outdated:)`. Sorted by name. Returns an empty
    /// list (never throws) when brew is absent, so a brew-less machine shows no tree.
    ///
    /// `leaves` deliberately excludes dependency-only formulae: the hundreds of
    /// transitive packages brew installs to satisfy others would bury the list, and
    /// the user only cares about what they asked for (the analog of "apps you have").
    public func installedLeaves() async throws -> [BrewInstalledFormula] {
        // The two reads are independent and each spawns a brew subprocess, and they
        // genuinely overlap because `runReading` awaits the executor, which awaits
        // the child (see `ChildProcess`): the `await` inside it is a real
        // suspension point, so this actor is free to start the second `async let`
        // while the first's subprocess is still running.
        //
        // Before `runReading` hopped off the actor (through `offCooperativePool`,
        // until `ChildProcess` replaced that hop), its body had no suspension point
        // at all — the whole Process spawn/read/wait ran synchronously on this
        // actor — so the second `async let` could not even begin until the first
        // one returned.
        // This comment used to claim the two reads ran concurrently; they did not.
        // Measured 2026-09-11, during review of this fix, against the real
        // (pre-fix) BrewFormulaService on a 14-core M3 Max under heavy load
        // (1-minute load average 10-20): two reads on the un-hopped actor took
        // 1357-1439 ms whether called in sequence or as an `async let` pair — i.e.
        // the pair bought nothing — while the identical two `brew` commands run on
        // two separate Dispatch threads took 760-783 ms.
        async let leafNames = readText(["leaves"])
        async let versionList = readText(["list", "--formula", "--versions"])

        // Await both even when leaves is empty: an unsuccessful versions read
        // must not turn that partial pass into a successful empty inventory.
        let (names, listedVersions) = try await (leafNames, versionList)
        let leaves = Set(Self.parseLines(names ?? ""))
        let versions = Self.parseVersions(listedVersions ?? "")

        return leaves.map { name in
            BrewInstalledFormula(
                name: name,
                // `leaves` prints a tap formula tap-qualified (`oven-sh/bun/bun`),
                // `list --versions` keys it by rack name (`bun`).
                installedVersion: versions[Self.shortName(name)] ?? "—",
                availableVersion: nil)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Re-stamp a fast `installedLeaves()` inventory with the available upgrades from
    /// `outdated()`, re-sorting so rows with an update float to the top — the second
    /// phase of the two-phase load. Pure (no subprocess), so it's trivially testable
    /// and runs instantly once both reads are in hand.
    public static func merge(
        _ inventory: [BrewInstalledFormula],
        outdated: [BrewOutdatedFormula]
    ) -> [BrewInstalledFormula] {
        let available = Dictionary(
            outdated.map { (BrewInstalledFormula.key(kind: $0.kind, name: $0.name), $0.currentVersion) },
            uniquingKeysWith: { a, _ in a })
        return inventory.map { f in
            BrewInstalledFormula(
                name: f.name,
                installedVersion: f.installedVersion,
                availableVersion: available[f.key],
                lifecycle: f.lifecycle,
                head: f.head,
                kind: f.kind,
                needsSudo: f.needsSudo,
                manualInstaller: f.manualInstaller,
                missingAppPath: f.missingAppPath,
                incompatibility: f.incompatibility)
        }
        .sorted { lhs, rhs in
            if lhs.hasUpdate != rhs.hasUpdate { return lhs.hasUpdate }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// `name` → installed version, parsed from `brew list --formula --versions`
    /// (each line is "name v1 [v2 …]"; we keep the last/newest version token).
    static func parseVersions(_ output: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard let name = parts.first, parts.count >= 2 else { continue }
            out[String(name)] = String(parts.last!)
        }
        return out
    }

    /// Non-empty whitespace-trimmed lines, for the one-name-per-line `brew leaves`.
    static func parseLines(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// The last path component of a possibly tap-qualified name: `bun` for
    /// `oven-sh/bun/bun`, `ripgrep` for `ripgrep`. That's the Cellar rack name.
    static func shortName(_ name: String) -> String {
        name.split(separator: "/").last.map(String.init) ?? name
    }

    /// The app source reads only homebrew/cask's catalog. A third-party tap
    /// must keep its package update route even when its bundle has an app row.
    static func thirdPartyCaskName(token: String, tap: String?) -> String? {
        guard let tap, !tap.isEmpty, tap != "homebrew/cask" else { return nil }
        return "\(tap)/\(shortName(token))"
    }

    /// Installed third-party-tap packages brew did not read from their tap — see
    /// `BrewUncheckedPackage`. Includes dependencies as well as leaves: brew can't
    /// tell which is which without loading the formula, and an unchecked dependency
    /// is exactly as unchecked.
    ///
    /// The verdict is brew's own, not a re-implementation of its trust rules
    /// (per-item trust, remote matching, `HOMEBREW_NO_REQUIRE_TAP_TRUST` all change
    /// what loads). A formula counts when `brew list --formula --full-name` (read
    /// from the keg's receipt, no loading) names it tap-qualified and
    /// `brew info --json=v2 --installed` lacks it. A cask counts when `info` lists it
    /// with `tap: null`, i.e. brew fell back to the Caskroom copy. `tap-info` and the
    /// cask's install receipt only supply the label and the tap name.
    ///
    /// Fails closed: a failed `brew info` read (which `runReading` turns into "")
    /// doesn't parse, and that yields [] — never "brew loaded none of them, so every
    /// listed package is unchecked". A failed `list` read yields no candidates.
    public func uncheckedPackages() async -> [BrewUncheckedPackage] {
        await installedReport().unchecked
    }

    /// What one pass over the installed packages finds: the unchecked ones
    /// (`uncheckedPackages()`), and Homebrew's deprecations of the formulae it did
    /// read — both come from the same `brew info --json=v2 --installed` read.
    public struct InstalledReport: Sendable, Equatable {
        public var unchecked: [BrewUncheckedPackage] = []
        /// Keyed by `full_name`, which is the name `brew leaves` prints (bare for
        /// homebrew/core, tap-qualified otherwise).
        public var lifecycles: [String: BrewLifecycle] = [:]
        /// Installed casks Homebrew deprecated or disabled.
        public var caskLifecycles: [BrewCaskLifecycle] = []
        /// Formulae whose keg in use was built from HEAD, keyed by `full_name`.
        public var headInstalls: [String: BrewHeadInstall] = [:]
        /// Casks needing a package row (app-less or third-party), sorted by name.
        public var appLessCasks: [BrewInstalledFormula] = []
        /// Official casks that install an app, with the apps they installed. Each
        /// is listed as a package only while its apps' rows found no update
        /// source (`BrewAppCask.unclaimed`).
        public var appCasks: [BrewAppCask] = []
        /// False when the cask part of `brew info` failed or was malformed:
        /// `appLessCasks` is empty for want of a read, and the last ones still stand.
        public var casksRead = true
        /// The formula half of `info` supplies lifecycle and HEAD facts.
        public var formulaeRead = true
        /// Unchecked verdicts need additional reads. Their failure must not
        /// remove a warning that an earlier complete pass established.
        public var uncheckedFormulaeRead = true
        public var uncheckedCasksRead = true
        /// Failures for the host to display beside its retained last results.
        public var readErrors: [String] = []
    }

    /// `extraFolders`: the folders the person added to the scan, which give an
    /// app a row as the default ones do (`caskFacts`).
    public func installedReport(extraFolders: [String] = []) async -> InstalledReport {
        async let formulaNames = runReading(["list", "--formula", "--full-name"])
        async let installedInfo = runReading(["info", "--json=v2", "--installed"])
        // Not `list --cask …` for anything: measured, `--versions` exits 1 outright
        // ("Refusing to load cask … from untrusted tap") when any installed cask is
        // untrusted, and `--full-name` prints such a cask bare.
        async let versionList = runReading(["list", "--formula", "--versions"])
        // Every formula and cask name brew can load — for the homebrew/core shapes
        // (`coreFormulaOrphans`). Local reads of the API's name lists (or the
        // taps), no network.
        async let availableFormulae = runReading(["formulae"])
        async let availableCasks = runReading(["casks"])

        let (namesRead, versionsRead, infoRead, formulaNamesRead, caskNamesRead) = await (
            formulaNames, versionList, installedInfo, availableFormulae, availableCasks)
        let fullNames = Self.parseLines(namesRead.output)
        let versions = Self.parseVersions(versionsRead.output)
        let info = infoRead.succeeded ? InstalledInfo(Data(infoRead.output.utf8)) : nil
        let formulaeRead = info?.formulae != nil
        let casksRead = info?.casks != nil
        var errors = [namesRead, versionsRead, infoRead, formulaNamesRead, caskNamesRead].compactMap(\.error)
        if infoRead.succeeded && (!formulaeRead || !casksRead) {
            errors.append(BrewError.malformedOutput(command: "info --json=v2 --installed").localizedDescription)
        }
        // Once per installed cask: a pkg cask's costs a few `pkgutil` reads.
        var facts: [String: CaskFacts] = [:]
        let targets = Self.appTargets(installedInfo: info)
        for token in Self.installedCaskTokens(installedInfo: info) {
            facts[token] = await caskFacts(token, targets[token] ?? [], extraFolders)
        }
        let caskInstallsAnApp: (String) -> Bool = { facts[$0]?.installsAnApp ?? false }
        let appLessCasks = Self.appLessCasks(installedInfo: info, facts: facts)
        let appCasks = Self.appCasks(installedInfo: info, facts: facts)
        let candidates = Self.uncheckedCandidates(
            formulaFullNames: fullNames,
            installedInfo: info,
            formulaVersions: versions,
            caskReceiptTap: caskReceiptTap,
            caskInstallsAnApp: caskInstallsAnApp)
        let orphans = Self.coreFormulaOrphans(
            formulaFullNames: fullNames,
            installedInfo: info,
            availableFormulae: Self.parseLines(formulaNamesRead.output),
            availableCasks: Self.parseLines(caskNamesRead.output),
            formulaVersions: versions)
        let lifecycles = Self.lifecycles(installedInfo: info)
        let caskLifecycles = Self.caskLifecycles(
            installedInfo: info, installsAnApp: caskInstallsAnApp, uncheckedRows: candidates)
        let headInstalls = Self.headInstalls(installedInfo: info)
        var tapRead = true
        var untrustedTaps: Set<String> = []
        if !candidates.isEmpty {
            // `--installed` rather than naming the taps: `tap-info` on a tap
            // that no longer exists would fail the whole read.
            let tapInfo = await runReading(["tap-info", "--json=v1", "--installed"])
            let parsedTaps = tapInfo.succeeded ? Self.parseUntrustedTaps(Data(tapInfo.output.utf8)) : nil
            tapRead = parsedTaps != nil
            if let error = tapInfo.error { errors.append(error) }
            else if !tapRead {
                errors.append(BrewError.malformedOutput(command: "tap-info --json=v1 --installed").localizedDescription)
            }
            untrustedTaps = parsedTaps ?? []
        }
        let unchecked = (Self.label(candidates, untrustedTaps: untrustedTaps) + orphans)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return InstalledReport(
            unchecked: unchecked, lifecycles: lifecycles, caskLifecycles: caskLifecycles,
            headInstalls: headInstalls, appLessCasks: appLessCasks, appCasks: appCasks,
            casksRead: casksRead, formulaeRead: formulaeRead,
            uncheckedFormulaeRead: formulaeRead && namesRead.succeeded && versionsRead.succeeded
                && formulaNamesRead.succeeded && caskNamesRead.succeeded
                && (tapRead || !candidates.contains { $0.kind == .formula }),
            uncheckedCasksRead: casksRead && (tapRead || !candidates.contains { $0.kind == .cask }),
            readErrors: errors)
    }

    /// A dictionary root can supply either half independently. A valid empty
    /// array clears earlier results, while a missing or malformed one retains them.
    struct InstalledInfo {
        let formulae: [[String: Any]]?
        let casks: [[String: Any]]?

        init?(_ data: Data) {
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            formulae = root["formulae"] as? [[String: Any]]
            casks = root["casks"] as? [[String: Any]]
        }
    }

    private static func parsesArray(_ key: String, in data: Data) -> Bool {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return root[key] is [[String: Any]]
    }

    /// Each installed cask's relocated `.app` targets — where brew put its
    /// apps — from `info --json=v2 --installed` (`"target"` beside each
    /// relocated artifact, Homebrew 7.0.8 `cask/cask.rb` `artifacts_list`).
    static func appTargets(installedInfo: InstalledInfo?) -> [String: [String]] {
        guard let casks = installedInfo?.casks else { return [:] }
        var out: [String: [String]] = [:]
        for c in casks {
            guard let token = c["token"] as? String else { continue }
            out[token] = ((c["artifacts"] as? [Any]) ?? []).compactMap { artifact -> String? in
                guard let target = (artifact as? [String: Any])?["target"] as? String,
                      target.lowercased().hasSuffix(".app") else { return nil }
                return target
            }
        }
        return out
    }

    /// Every cask token `info --json=v2 --installed` lists. [] for a read that
    /// doesn't parse.
    static func installedCaskTokens(installedInfo: InstalledInfo?) -> [String] {
        guard let casks = installedInfo?.casks else { return [] }
        return casks.compactMap { $0["token"] as? String }
    }

    /// Installed app-less casks and third-party GUI casks, as
    /// Brew tree rows: version, Homebrew's deprecation, whether the upgrade needs
    /// sudo. A cask brew read from its Caskroom copy (`"tap": null`, an untrusted
    /// tap) is not one: it is an unchecked row (`uncheckedCandidates`), which
    /// says why it has no update line. A token missing from `facts` is left out.
    static func appLessCasks(
        installedInfo: InstalledInfo?, facts: [String: CaskFacts],
        osVersion: String = HostOS.numericVersion(), hostArchitecture: HostArch = .current
    ) -> [BrewInstalledFormula] {
        guard let casks = installedInfo?.casks else { return [] }
        return casks.compactMap { c -> BrewInstalledFormula? in
            guard
                !(c["tap"] is NSNull),
                let token = c["token"] as? String,
                let fact = facts[token]
            else { return nil }
            let tapName = thirdPartyCaskName(token: token, tap: c["tap"] as? String)
            // Only the app route rechecks the Classic track and Store receipt
            // after fetching. A package action would bypass those gates for
            // Next or an unscanned target. Keep blocked missing-app diagnostics.
            if tapName?.lowercased() == com_aimessoft_nipaplay.classicCask, fact.missingAppPath == nil {
                return nil
            }
            guard !fact.installsAnApp || tapName != nil || fact.missingAppPath != nil else { return nil }
            let manual = ((c["artifacts"] as? [Any]) ?? []).contains { artifact in
                (((artifact as? [String: Any])?["installer"] as? [Any]) ?? []).contains {
                    ($0 as? [String: Any])?["manual"] != nil
                }
            }
            return BrewInstalledFormula(
                name: tapName ?? token,
                installedVersion: (c["installed"] as? String) ?? "—",
                availableVersion: nil,
                lifecycle: BrewLifecycle.parse(c),
                kind: .cask,
                needsSudo: fact.needsSudo,
                manualInstaller: manual,
                missingAppPath: fact.missingAppPath,
                incompatibility: CaskIncompatibility.check(
                    macOS: CaskMacOSRequirement.parse(dependsOn: c["depends_on"]),
                    architectures: HomebrewCaskCatalog.architectures(dependsOn: c["depends_on"]),
                    osVersion: osVersion, hostArchitecture: hostArchitecture))
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Installed homebrew/cask casks whose apps have rows, with those apps' paths.
    /// Ordinary app casks are conditional package fallbacks; suites retain their
    /// package row permanently because that is the unit Brew upgrades.
    /// Read from Homebrew's catalog like any other row: an untrusted-tap copy
    /// (`"tap": null`) is not one.
    static func appCasks(
        installedInfo: InstalledInfo?, facts: [String: CaskFacts],
        osVersion: String = HostOS.numericVersion(), hostArchitecture: HostArch = .current
    ) -> [BrewAppCask] {
        guard let casks = installedInfo?.casks else { return [] }
        return casks.compactMap { c -> BrewAppCask? in
            guard
                !(c["tap"] is NSNull),
                let token = c["token"] as? String,
                thirdPartyCaskName(token: token, tap: c["tap"] as? String) == nil,
                let fact = facts[token], fact.installsAnApp, fact.missingAppPath == nil
            else { return nil }
            let manual = ((c["artifacts"] as? [Any]) ?? []).contains { artifact in
                (((artifact as? [String: Any])?["installer"] as? [Any]) ?? []).contains {
                    ($0 as? [String: Any])?["manual"] != nil
                }
            }
            return BrewAppCask(
                row: BrewInstalledFormula(
                    name: token,
                    installedVersion: (c["installed"] as? String) ?? "—",
                    availableVersion: nil,
                    lifecycle: BrewLifecycle.parse(c),
                    kind: .cask,
                    needsSudo: fact.needsSudo,
                    manualInstaller: manual,
                    incompatibility: CaskIncompatibility.check(
                        macOS: CaskMacOSRequirement.parse(dependsOn: c["depends_on"]),
                        architectures: HomebrewCaskCatalog.architectures(dependsOn: c["depends_on"]),
                        osVersion: osVersion, hostArchitecture: hostArchitecture)),
                appPaths: fact.appPaths,
                isSuite: fact.isSuite)
        }
        .sorted { $0.row.name.localizedCaseInsensitiveCompare($1.row.name) == .orderedAscending }
    }

    /// `BrewHeadInstall` for every formula whose keg in use is a HEAD one, keyed by
    /// `full_name`. [] for a read that doesn't parse.
    static func headInstalls(installedInfo: InstalledInfo?) -> [String: BrewHeadInstall] {
        guard let formulae = installedInfo?.formulae else { return [:] }
        var out: [String: BrewHeadInstall] = [:]
        for f in formulae {
            guard let head = BrewHeadInstall.parse(f) else { continue }
            out[head.name] = head
        }
        return out
    }

    /// `BrewCaskLifecycle` for every cask `info --json=v2 --installed` flags, by
    /// token. [] for a read that doesn't parse.
    static func caskLifecycles(
        installedInfo: InstalledInfo?, installsAnApp: (String) -> Bool, uncheckedRows: [BrewUncheckedPackage] = []
    ) -> [BrewCaskLifecycle] {
        guard let casks = installedInfo?.casks else { return [] }
        var out: [BrewCaskLifecycle] = []
        for c in casks {
            guard let token = c["token"] as? String, let lifecycle = BrewLifecycle.parse(c) else { continue }
            // `{"app": ["Foo.app"], "target": "/Applications/Foo.app"}` — the
            // target is where it landed, renamed or not: brew adds it to every
            // relocated artifact as `Relocated#target`, which resolves a
            // `target:` rename under the appdir (Homebrew 7.0.8 `cask/cask.rb`
            // `artifacts_list`, `cask/artifact/relocated.rb`). Measured on this
            // Mac's bartender: `"target": "/Applications/Bartender 7.app"`.
            let appPaths = ((c["artifacts"] as? [Any]) ?? []).compactMap { artifact -> String? in
                guard let a = artifact as? [String: Any], a["app"] != nil else { return nil }
                return a["target"] as? String
            }
            // Not just "has an `app` artifact": its app may be gone (`caskFacts`).
            let hasApp = installsAnApp(token)
            // Reuse the receipt-backed identity from this read. The UI may
            // still have an unchecked row from an earlier read of another tap.
            let uncheckedID = uncheckedRows.first { $0.kind == .cask && $0.name == token }?.id
            out.append(BrewCaskLifecycle(
                token: token,
                installedVersion: (c["installed"] as? String) ?? "—",
                appPaths: appPaths,
                installsAnApp: hasApp,
                lifecycle: lifecycle, uncheckedPackageID: uncheckedID))
        }
        return out.sorted { $0.token.localizedCaseInsensitiveCompare($1.token) == .orderedAscending }
    }

    /// `BrewLifecycle` for every formula `info --json=v2 --installed` flags, keyed
    /// by `full_name`. [] for a read that doesn't parse.
    static func lifecycles(installedInfo: InstalledInfo?) -> [String: BrewLifecycle] {
        guard let formulae = installedInfo?.formulae else { return [:] }
        var out: [String: BrewLifecycle] = [:]
        for f in formulae {
            guard let name = f["full_name"] as? String, let lifecycle = BrewLifecycle.parse(f) else { continue }
            out[name] = lifecycle
        }
        return out
    }

    /// Installed homebrew/core formulae that homebrew/core no longer has under
    /// that name — `.renamed`, `.movedToCask` or `.removed`, see
    /// `BrewUncheckedPackage`. A name `brew formulae` doesn't list is one of:
    ///
    /// - renamed: an installed formula's `oldnames` holds it (brew loads the new
    ///   formula for the old keg — `info --installed` lists `alloy-analyzer` with
    ///   `oldnames: ["alloy"]` for a keg named alloy);
    /// - an alias now (an installed formula's `aliases` holds it): brew resolves
    ///   that itself, so it isn't reported;
    /// - moved to a cask: `brew casks` lists the same name — the verdict brew gives
    ///   once the keg is gone ("Found a cask named "azure-cli" instead.");
    /// - otherwise removed.
    ///
    /// Only bare names: `list --full-name` prints a homebrew/core formula bare and a
    /// tap's tap-qualified, and a tap formula brew can't load is `uncheckedCandidates`'
    /// business.
    ///
    /// Fails closed: an empty `availableFormulae` or an `installedInfo` that
    /// doesn't parse yields [] — never
    /// "brew has no formulae, so every installed one is gone", and never a rename
    /// read as a removal because the read that names renames failed.
    static func coreFormulaOrphans(
        formulaFullNames: [String],
        installedInfo: InstalledInfo?,
        availableFormulae: [String],
        availableCasks: [String],
        formulaVersions: [String: String]
    ) -> [BrewUncheckedPackage] {
        guard !availableFormulae.isEmpty, let installed = installedInfo?.formulae else { return [] }
        var renamedTo: [String: String] = [:]
        var aliases: Set<String> = []
        for f in installed {
            guard let name = f["name"] as? String else { continue }
            for old in (f["oldnames"] as? [String]) ?? [] { renamedTo[old] = name }
            aliases.formUnion((f["aliases"] as? [String]) ?? [])
        }
        let formulae = Set(availableFormulae)
        let casks = Set(availableCasks)
        return formulaFullNames
            .filter { !$0.contains("/") && !formulae.contains($0) && !aliases.contains($0) }
            .map { name in
                let reason: BrewUncheckedPackage.Reason =
                    renamedTo[name].map { .renamed(to: $0) }
                    ?? (casks.contains(name) ? .movedToCask : .removed)
                return BrewUncheckedPackage(
                    fullName: name, kind: .formula,
                    installedVersion: formulaVersions[name] ?? "—",
                    reason: reason)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Pure core of `uncheckedPackages()`: every candidate carries `.unreadable`
    /// until `label` looks at `tap-info`. `installedInfo` that doesn't parse → []
    /// (fail closed).
    static func uncheckedCandidates(
        formulaFullNames: [String],
        installedInfo: InstalledInfo?,
        formulaVersions: [String: String],
        caskReceiptTap: (String) -> String?,
        caskInstallsAnApp: (String) -> Bool
    ) -> [BrewUncheckedPackage] {
        guard let installedInfo else { return [] }
        // Each half has its own validity flag in InstalledReport. An unreadable
        // cask array must not discard a successful formula warning, or vice versa.
        let formulae = installedInfo.formulae ?? []
        let casks = installedInfo.casks ?? []

        // Official formulae are listed bare (`ripgrep`); only tap-qualified ones can
        // be from an untrusted tap. (A bare one missing from `info` failed to load
        // for some other reason — not this type's business.)
        //
        // Matched by rack name, not full name: `list --full-name` takes the tap from
        // the keg's receipt, but a formula that has since moved taps is loaded by
        // bare name (`Formulary.from_keg` retries without the tap), so `info` says
        // `foo` for a keg `list` calls `someuser/tap/foo` — checked, not unchecked.
        // One rack per name, so a loaded rack name can't belong to a different keg.
        let loadedRacks = Set(formulae.compactMap { $0["name"] as? String })
        var out: [BrewUncheckedPackage] = []
        for fullName in formulaFullNames
        where fullName.split(separator: "/").count == 3 && !loadedRacks.contains(shortName(fullName)) {
            out.append(BrewUncheckedPackage(
                fullName: fullName, kind: .formula,
                installedVersion: formulaVersions[shortName(fullName)] ?? "—",
                reason: .unreadable))
        }

        // `tap` is set for a cask read from its tap or the API (`homebrew/cask`), and
        // JSON null when brew fell back to the Caskroom copy. `NSNull` is what a
        // present-but-null key decodes to; an absent key is not that signal.
        //
        // Third-party taps retain the unchecked warning even with an app row;
        // the official app catalog cannot check that tap on their behalf.
        for cask in casks where cask["tap"] is NSNull {
            guard let token = cask["token"] as? String else { continue }
            let tap = caskReceiptTap(token)
            let hasApp = caskInstallsAnApp(token)
            guard thirdPartyCaskName(token: token, tap: tap) != nil
                    || !hasApp else { continue }
            let fullName = tap.map { "\($0)/\(token)" } ?? token
            out.append(BrewUncheckedPackage(
                fullName: fullName, kind: .cask,
                installedVersion: (cask["installed"] as? String) ?? "—",
                reason: .unreadable))
        }

        return out.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// Names of installed taps `brew tap-info --json=v1` marks `"trusted": false`.
    /// That field is tap-level only (`Trust.trusted_tap?`), which is fine here: it
    /// only labels packages brew has already declined to read.
    static func parseUntrustedTaps(_ data: Data) -> Set<String>? {
        guard let taps = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return nil }
        return Set(taps.compactMap { t in
            (t["trusted"] as? Bool) == false ? t["name"] as? String : nil
        })
    }

    static func label(
        _ candidates: [BrewUncheckedPackage], untrustedTaps: Set<String>
    ) -> [BrewUncheckedPackage] {
        candidates.map { p in
            BrewUncheckedPackage(
                fullName: p.fullName, kind: p.kind, installedVersion: p.installedVersion,
                reason: p.tap.map(untrustedTaps.contains) == true ? .tapNotTrusted : .unreadable)
        }
    }

    /// `source.tap` from `<Caskroom>/<token>/.metadata/INSTALL_RECEIPT.json`
    /// (measured present on both an API-installed and a local-tap cask).
    static func realCaskReceiptTap(
        _ token: String,
        caskroomPaths: [String] = BrewLocalInventory.defaultCaskroomPaths
    ) -> String? {
        for root in caskroomPaths {
            let url = URL(fileURLWithPath: root)
                .appendingPathComponent(token)
                .appendingPathComponent(".metadata/INSTALL_RECEIPT.json")
            guard
                let data = try? Data(contentsOf: url),
                let receipt = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let source = receipt["source"] as? [String: Any],
                let tap = source["tap"] as? String, !tap.isEmpty
            else { continue }
            return tap
        }
        return nil
    }

    /// Preserve success separately from the text: a successful empty list clears
    /// the last inventory, while a failed command leaves the last answer intact.
    private struct Reading: Sendable {
        var output: String = ""
        var succeeded = false
        var error: String?
    }

    private func readText(_ arguments: [String]) async throws -> String? {
        guard let outcome = try await executor(arguments) else { return nil }
        guard outcome.status == 0 else {
            throw BrewError.failed(
                code: outcome.status, output: String(data: outcome.stdout, encoding: .utf8) ?? "")
        }
        guard let output = String(data: outcome.stdout, encoding: .utf8) else {
            throw BrewError.malformedOutput(command: arguments.joined(separator: " "))
        }
        return output
    }

    /// Read the version of the same Homebrew used for package upgrades.
    public func installedHomebrewVersion() async -> String? {
        let result = await runReading(["--version"])
        let prefix = "Homebrew "
        guard let line = result.output.split(whereSeparator: \.isNewline).first,
              line.hasPrefix(prefix)
        else { return nil }
        let version = String(line.dropFirst(prefix.count))
        guard HomebrewSelfUpdatePolicy.releaseComponents(version, allowingDescribeSuffix: true) != nil
        else { return nil }
        return version
    }

    /// Report reads are independent and remain best-effort, carrying validity
    /// and an explanation rather than translating failure into a successful [].
    private func runReading(_ arguments: [String]) async -> Reading {
        do {
            guard let output = try await readText(arguments) else {
                return Reading(error: BrewError.brewNotFound.localizedDescription)
            }
            return Reading(output: output, succeeded: true)
        } catch {
            return Reading(error: "brew \(arguments.joined(separator: " ")): \(error.localizedDescription)")
        }
    }

    /// The real `Executor`: locate `brew`, spawn it read-only (never an implicit
    /// `brew update`), and await its exit.
    ///
    /// This is the ONLY place `HomebrewInstaller.brewPath()` is consulted for the
    /// four read paths in this actor — `outdated()`, `installedLeaves()`,
    /// `uncheckedPackages()` and `outdatedCasks()` — keeping that check out of
    /// those methods themselves is what lets a fake `Executor` answer "no brew" on
    /// its own, without a test asking the actual host underneath its own fixture.
    ///
    /// On failure, include stderr in the diagnostic. Successful JSON is stdout
    /// alone, so deprecation warnings cannot corrupt a valid response. ChildProcess
    /// drains both streams concurrently.
    ///
    /// Runs to completion if the caller is cancelled, although it only reads. The
    /// caller does not stop when cancelled: the view's refresh may be cancelled
    /// when the popover closes, but still publishes the completed read. Letting
    /// this small read finish avoids manufacturing a check failure on every close.
    ///
    /// `brewPath` is a parameter so a test can hand in an invented script and still
    /// exercise this real executor, cancellation policy included.
    static func executor(brewPath: @escaping @Sendable () -> String?, offline: Bool = false) -> Executor {
        { arguments in
            guard let brew = brewPath() else { return nil }
            var env = await LoginShellEnvironment.commandEnvironment()
            env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
            env["HOMEBREW_NO_ENV_HINTS"] = "1"
            // A cold API cache still downloads metadata with NO_AUTO_UPDATE.
            // Offline inventory uses the local definitions and receipts only.
            if offline {
                env["HOMEBREW_NO_INSTALL_FROM_API"] = "1"
                env["HOMEBREW_NO_ANALYTICS"] = "1"
            }
            let outcome = try await ChildProcess.run(
                brew, arguments, environment: env,
                onCancel: .runToCompletion)
            var output = outcome.standardOutput
            if !outcome.succeeded, !outcome.standardError.isEmpty {
                if !output.isEmpty { output.append(Data("\n".utf8)) }
                output.append(outcome.standardError)
            }
            return (outcome.terminationStatus, output)
        }
    }

    /// Every outdated cask, by the name its package row would have (tap-qualified
    /// for a third-party cask). Which of them get a row is the caller's call:
    /// app-less and third-party casks always, an official app cask only while its
    /// apps found no update source (`BrewAppCask.unclaimed`) — see
    /// `BrewOutdatedFormula` for why GUI casks are otherwise left to their app rows.
    ///
    /// Non-greedy on purpose: `--greedy` would pull in `auto_updates` casks, whose
    /// update channel is the app's own updater, not brew.
    ///
    /// An absent Brew returns []; a failed command or malformed JSON throws so
    /// the host can retain the last successful verdict instead of clearing it.
    public func outdatedCasks(extraFolders: [String] = []) async throws -> [BrewOutdatedFormula] {
        let arguments = ["outdated", "--cask", "--json=v2"]
        guard let output = try await readText(arguments) else { return [] }
        let data = Data(output.utf8)
        guard Self.parsesArray("casks", in: data) else {
            throw BrewError.malformedOutput(command: arguments.joined(separator: " "))
        }
        var out: [BrewOutdatedFormula] = []
        for cask in Self.parseCasks(data) {
            let token = Self.shortName(cask.name)
            let tapName = Self.thirdPartyCaskName(token: token, tap: caskReceiptTap(token))
            // Every cask, app or not: the caller keeps only those with a package
            // row (`InstalledReport.appLessCasks`, and an `appCasks` entry while
            // its apps found no update source), and decides that from the same read.
            out.append(BrewOutdatedFormula(
                name: tapName ?? cask.name, installedVersion: cask.installedVersion,
                currentVersion: cask.currentVersion, kind: .cask))
        }
        return out
    }

    /// What an installed cask put on disk, as far as two surfaces care: whether
    /// the scanner gives it an app row, and whether its upgrade runs under sudo.
    struct CaskFacts: Sendable, Equatable {
        /// It has scannable member app rows. Ordinary casks use those rows as
        /// their update surface; suites still keep their one package action.
        var installsAnApp: Bool
        /// The apps it installed that have rows, standardized paths. Empty when
        /// `installsAnApp` is false.
        var appPaths: [String] = []
        /// It installs a pkg (or its `uninstall` names `pkgutil:` receipts), which
        /// brew runs under `/usr/bin/sudo` (`cask/artifact/pkg.rb`
        /// `requires_sudo?`, Homebrew 7.0.10).
        var needsSudo: Bool
        var missingAppPath: String? = nil
        /// Registered `suite` directories are upgraded as one package even when
        /// their scannable member apps use different version schemes.
        var isSuite = false
    }

    /// `CaskFacts`, read off brew's own record, the Caskroom and the package
    /// receipts rather than the cask definition, so it needs no network and no
    /// catalog load.
    ///
    /// "Installs an app" means the scanner gives one of the cask's apps a row:
    /// a bundle that exists, directly inside a scan root or one plain subfolder
    /// (`AppScanner.defaultLocations` and the person's own, `extraFolders`), with
    /// a version (`AppScanner.hasRow`). Anything short of that would drop the
    /// cask from the Brew tree with no app row to stand for it — invisible
    /// (#1617). Where a cask's apps are:
    ///
    /// - `appTargets`: where brew put each relocated artifact, from `brew info
    ///   --json=v2 --installed` (`"target"`, Homebrew 7.0.8 `cask/cask.rb`
    ///   `artifacts_list`). An app moved into a scanned folder counts — not one
    ///   the person since deleted (bartender's and dropbox's links on the
    ///   machine this was written on point at nothing), nor `box-tools`'
    ///   `~/Library/Application Support/Box/…` or a service's `~/Library/Services`.
    /// - Without that record (`outdatedCasks`, which reads none), the Caskroom:
    ///   brew links each moved artifact's staged path to where it went
    ///   (`cask/artifact/moved.rb` `post_move`, `FileUtils.ln_sf target,
    ///   source`), and a link's destination is taken the same way. A `.app`
    ///   that is a real directory stayed in the Caskroom: an `installer`'s own
    ///   bundle (`Battle.net-Setup.app`), not what it installed. Only the first
    ///   levels are walked, never into a bundle: a CLI's staged tree can be
    ///   thousands of files (azure-cli's `libexec`).
    /// - The receipts of its `uninstall` stanza's `pkgutil:` ids, read from the
    ///   install receipt: brew records no path for a pkg (`receiptApps`).
    ///   `zulu@25`'s wrote `/Library/Java/JavaVirtualMachines/zulu-25.jdk`, no
    ///   app; aTrust's `/Library/sangfor/SDP/aTrust.app`, an app the scanner
    ///   never sees.
    ///
    /// What can't be read — no record, no `pkgutil:` stanza, no receipt matching
    /// it, a pkgutil read that failed — counts as no app. The cost of being
    /// wrong that way is a second row for an app that has one; the other way, a
    /// cask shown nowhere.
    static func caskFacts(
        caskToken: String,
        appTargets: [String]? = nil,
        extraFolders: [String] = [],
        caskroomPaths: [String] = BrewLocalInventory.defaultCaskroomPaths,
        scannedFolders: [String] = AppScanner.defaultLocations.map(\.path),
        hasRow: (URL) -> Bool = AppScanner.hasRow,
        receiptApps: (_ pkgutilPattern: String) async -> [String]? = {
            await BrewFormulaService.receiptApps(pkgutilPattern: $0)
        }
    ) async -> CaskFacts {
        let fm = FileManager.default
        let scanned = Set((scannedFolders + extraFolders).map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        func isShown(_ appPath: String) -> Bool {
            let app = URL(fileURLWithPath: appPath).standardizedFileURL
            let parent = app.deletingLastPathComponent()
            if scanned.contains(parent.path) { return hasRow(app) }
            // Match scan()'s one-level descent, including its hidden-entry and
            // plain-folder exclusions. A deeper app still needs a custom root.
            guard scanned.contains(parent.deletingLastPathComponent().path),
                  AppScanner.isPlainFolder(parent),
                  (try? parent.resourceValues(forKeys: [.isHiddenKey]))?.isHidden == false,
                  (try? app.resourceValues(forKeys: [.isHiddenKey]))?.isHidden == false
            else { return false }
            return hasRow(app)
        }
        let roots = caskroomPaths.map { URL(fileURLWithPath: $0).appendingPathComponent(Self.shortName(caskToken)) }
        var shown: Set<String> = []
        func record(_ appPath: String) {
            if isShown(appPath) { shown.insert(URL(fileURLWithPath: appPath).standardizedFileURL.path) }
        }
        appTargets?.forEach(record)
        let suitePaths = BrewLocalInventory.suiteAppPaths(
            token: Self.shortName(caskToken), caskroomPaths: caskroomPaths)
        suitePaths.forEach(record)
        let isSuite = roots.contains { root in
            guard let version = BrewLocalInventory.installedVersion(
                inCaskDirectory: root, token: Self.shortName(caskToken)) else { return false }
            return !BrewLocalInventory.registeredSuiteTargets(directory: root, version: version).isEmpty
        }
        var hasPkg = false
        for root in roots {
            guard let versions = try? fm.contentsOfDirectory(
                at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            else { continue }
            for version in versions {
                guard let walk = fm.enumerator(
                    at: version, includingPropertiesForKeys: [.isSymbolicLinkKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
                else { continue }
                while let entry = walk.nextObject() as? URL {
                    if walk.level >= Self.stagedDepth { walk.skipDescendants() }
                    switch entry.pathExtension.lowercased() {
                    case "app":
                        guard
                            appTargets == nil,
                            let link = try? fm.destinationOfSymbolicLink(atPath: entry.path)
                        else { continue }
                        let destination = URL(fileURLWithPath: link, relativeTo: entry.deletingLastPathComponent())
                        record(destination.path)
                    case "pkg", "mpkg":
                        hasPkg = true
                    default:
                        continue
                    }
                }
            }
        }
        var needsSudo = hasPkg
        for root in roots {
            let patterns = pkgutilPatterns(
                installReceipt: (try? Data(contentsOf: root.appendingPathComponent(".metadata/INSTALL_RECEIPT.json"))) ?? Data())
            guard !patterns.isEmpty else { continue }
            // Its uninstall forgets receipts and deletes what they list, as root.
            needsSudo = true
            // Every pattern, even once an app is found: `appPaths` must hold all
            // of them for `BrewAppCask.unclaimed`.
            for pattern in patterns {
                (await receiptApps(pattern))?.forEach(record)
            }
        }
        let missing = BrewLocalInventory.missingRegisteredAppPath(
            token: Self.shortName(caskToken), caskroomPaths: caskroomPaths)
        return CaskFacts(installsAnApp: !shown.isEmpty, appPaths: shown.sorted(), needsSudo: needsSudo,
                         missingAppPath: missing, isSuite: isSuite)
    }

    /// How deep `caskFacts` walks a version directory: `Foo/Foo.app` is level 2.
    static let stagedDepth = 3

    /// The `pkgutil:` patterns of the `uninstall` stanza a Caskroom
    /// `INSTALL_RECEIPT.json` records under `uninstall_artifacts` — the same
    /// `{"uninstall": [{"pkgutil": "id" | ["id", …], …}]}` shape `info --json=v2`
    /// prints, since brew writes both from `Cask#artifacts_list` (Homebrew 7.0.10
    /// `cask/tab.rb`). [] for a receipt that doesn't parse.
    static func pkgutilPatterns(installReceipt: Data) -> [String] {
        guard
            let receipt = try? JSONSerialization.jsonObject(with: installReceipt) as? [String: Any],
            let artifacts = receipt["uninstall_artifacts"] as? [[String: Any]]
        else { return [] }
        return artifacts
            .flatMap { ($0["uninstall"] as? [[String: Any]]) ?? [] }
            .flatMap { directive -> [String] in
                if let one = directive["pkgutil"] as? String { return [one] }
                return (directive["pkgutil"] as? [String]) ?? []
            }
    }

    /// The app bundles the packages a `pkgutil:` pattern matches installed, as
    /// absolute paths (`appBundles`); nil when no receipt matches or one can't
    /// be read. The pattern is a regex, as brew treats it: `uninstall` resolves
    /// it with `pkgutil --pkgs=<pattern>` (Homebrew 7.0.10 `cask/pkg.rb`
    /// `Pkg.all_matching`).
    static func receiptApps(pkgutilPattern: String) async -> [String]? {
        func lines(_ arguments: [String]) async -> [String]? {
            guard
                let outcome = try? await ChildProcess.run(
                    "/usr/sbin/pkgutil", arguments, standardError: .discard, onCancel: .runToCompletion),
                outcome.terminationStatus == 0
            else { return nil }
            return String(decoding: outcome.standardOutput, as: UTF8.self)
                .split(separator: "\n").map(String.init)
        }
        guard let ids = await lines(["--pkgs=\(pkgutilPattern)"]), !ids.isEmpty else { return nil }
        var apps: [String] = []
        for id in ids {
            guard
                let info = await lines(["--pkg-info", id]),
                let volume = Self.pkgInfoField("volume", in: info),
                let location = Self.pkgInfoField("location", in: info),
                let dirs = await lines(["--only-dirs", "--files", id])
            else { return nil }
            apps += appBundles(volume: volume, location: location, directories: dirs)
        }
        return apps
    }

    /// A `pkgutil --pkg-info` field's value, `name: value`, trimmed — so an
    /// empty one reads the same with or without the space after the colon.
    static func pkgInfoField(_ name: String, in lines: [String]) -> String? {
        lines.first { $0.hasPrefix("\(name):") }
            .map { String($0.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces) }
    }

    /// The app bundles one receipt installed: each directory it wrote, under its
    /// volume and install location, cut at its first component ending in `.app`.
    /// The location counts too — measured on this Mac, Tailscale's receipt has
    /// location `Applications/Tailscale.app` and lists only `Contents/…` under
    /// it, while `com.azulsystems.zulu.25`'s is
    /// `Library/Java/JavaVirtualMachines/zulu-25.jdk` with no `.app` in its 673
    /// files. pkgutil prints a location relative to the volume, and an empty
    /// one for the volume's root: `location: ` with its trailing space
    /// (measured, `pkgutil --pkg-info com.youqu.todesk.mac`, macOS 27.2).
    static func appBundles(volume: String, location: String, directories: [String]) -> [String] {
        let base = ([volume] + location.split(separator: "/").map(String.init))
        var out: [String] = []
        for directory in [""] + directories {
            let components = base + directory.split(separator: "/").map(String.init)
            guard let end = components.indices.dropFirst().first(where: {
                components[$0].lowercased().hasSuffix(".app")
            }) else { continue }
            let path = URL(fileURLWithPath: components[0])
                .appendingPathComponent(components[1...end].joined(separator: "/")).path
            if !out.contains(path) { out.append(path) }
        }
        return out
    }

    /// Parse the `casks` array of an `outdated --json=v2` payload. Same shape as
    /// `parse`, minus pinned entries — a pinned cask is deliberately held back, so
    /// offering to upgrade it would fight the user's own decision.
    static func parseCasks(_ data: Data) -> [BrewOutdatedFormula] {
        guard
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let casks = root["casks"] as? [[String: Any]]
        else { return [] }

        var out: [BrewOutdatedFormula] = []
        for c in casks {
            guard
                let name = c["name"] as? String,
                let current = c["current_version"] as? String,
                let installed = (c["installed_versions"] as? [String])?.last,
                (c["pinned"] as? Bool) != true
            else { continue }
            out.append(BrewOutdatedFormula(
                name: name,
                installedVersion: installed,
                currentVersion: current,
                kind: .cask
            ))
        }
        return out
    }

    /// Parse the `--json=v2` payload's `formulae` array. Tolerant: skips any entry
    /// missing a name or a usable installed/current version rather than failing the
    /// whole list.
    static func parse(_ data: Data) -> [BrewOutdatedFormula] {
        guard
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let formulae = root["formulae"] as? [[String: Any]]
        else { return [] }

        var out: [BrewOutdatedFormula] = []
        for f in formulae {
            guard
                let name = f["name"] as? String,
                let current = f["current_version"] as? String,
                let installed = (f["installed_versions"] as? [String])?.last,
                (f["pinned"] as? Bool) != true
            else { continue }
            out.append(BrewOutdatedFormula(
                name: name,
                installedVersion: installed,
                currentVersion: current
            ))
        }
        return out.sorted { $0.name < $1.name }
    }

    /// Run `brew upgrade --formula`, then upgrade `casks` by token
    /// (`brew upgrade --cask <tokens…>`), streaming output lines. The formula
    /// run upgrades every outdated formula at once — the bulk action, mirroring
    /// a bare terminal `brew upgrade` but scoped so casks (and their
    /// distribution channel) are never touched. The casks are always named —
    /// never a bare `brew upgrade --cask`, which would sweep GUI casks this
    /// surface doesn't own: callers pass only the app-less casks
    /// `outdatedCasks()` returned, or none.
    ///
    /// As `upgrade(formula:)`: everything downloads first, where a cancel stops
    /// it (`prefetch`, and `brew fetch --cask` of the casks), then both upgrades
    /// run as one commit. A cask pass after a formula run that failed never
    /// starts, as before.
    ///
    /// The cask pass's sudo asks `password` (`BrewAskPass`); with none, a pkg
    /// cask fails there as it always did. Returns the number of casks upgraded,
    /// excluding targets that went missing after the list was read.
    @discardableResult
    public func upgradeAll(
        casks tokens: [String],
        password: SudoPasswordPrompt? = nil,
        onOutput: @Sendable @escaping (String) -> Void
    ) async throws -> Int {
        try await HomebrewInstaller.validateCaskOwners(tokens, selectedBrew: brewPath())
        let formulae = ["upgrade", "--formula"]
        try await prefetch(formulae, kind: "--formula", onOutput: onOutput)
        if !tokens.isEmpty {
            let (fetch, _) = try await launch(
                ["fetch", "--cask", "--"] + tokens, environment: ["HOMEBREW_NO_AUTO_UPDATE": "1"],
                onCancel: .interruptChild, onOutput: onOutput)
            if !fetch.succeeded {
                Log.install.notice("brew fetch --cask \(tokens.joined(separator: " "), privacy: .public) exited \(fetch.terminationStatus, privacy: .public): the upgrade downloads what is missing")
            }
        }
        return try await InstallCommit.run("brew upgrade") {
            try await self.run(formulae, environment: ["HOMEBREW_NO_AUTO_UPDATE": "1"], onOutput: onOutput)
            return try await self.runCaskUpgrade(tokens, password: password, onOutput: onOutput)
        }
    }

    /// Upgrade one package-row cask (`brew upgrade --cask <token>`), the per-row
    /// action for a cask in the workbench Brew list. As `upgrade(formula:)`: a
    /// cancellable download first, then the upgrade as the commit. Its sudo, a
    /// pkg's, asks `password`.
    public func upgrade(
        cask token: String,
        password: SudoPasswordPrompt?,
        onOutput: @Sendable @escaping (String) -> Void
    ) async throws {
        try await HomebrewInstaller.validateCaskOwners([token], selectedBrew: brewPath())
        try await prefetch(["upgrade", "--cask"], operands: [token], kind: "--cask", onOutput: onOutput)
        try await InstallCommit.run("brew upgrade") {
            _ = try await self.runCaskUpgrade([token], password: password, onOutput: onOutput)
        }
    }

    /// `brew upgrade --cask <tokens…>` with brew's sudo pointed at `password`.
    /// The panel names the casks that run a pkg (`CaskFacts.needsSudo`) — all
    /// of them when none reads so, since a sudo came from somewhere.
    private func runCaskUpgrade(
        _ tokens: [String],
        password: SudoPasswordPrompt?,
        onOutput: @Sendable @escaping (String) -> Void
    ) async throws -> Int {
        try await HomebrewInstaller.validateCaskOwners(tokens, selectedBrew: brewPath())
        var eligible: [String] = []
        var sudoTokens: [String] = []
        // Re-read after downloads: a bundle can have moved since the list was
        // read or while this run was waiting behind another one.
        for token in tokens {
            let facts = await caskFacts(token, nil, [])
            if facts.missingAppPath != nil {
                Log.install.notice("brew upgrade \(token, privacy: .public): skipped — registered app path is missing")
                continue
            }
            eligible.append(token)
            if facts.needsSudo { sudoTokens.append(token) }
        }
        guard !eligible.isEmpty else { return 0 }
        let targets = eligible
        try await BrewAskPass.withChannel(
            packages: sudoTokens.isEmpty ? targets : sudoTokens, prompt: password, isSudo: askpassIsSudo
        ) { askpass in
            try await self.run(
                ["upgrade", "--cask", "--"] + targets,
                environment: askpass.merging(["HOMEBREW_NO_AUTO_UPDATE": "1"]) { a, _ in a },
                onOutput: onOutput)
        }
        return targets.count
    }

    /// Upgrade a single formula by name (`brew upgrade --formula <name>`). The
    /// `--formula` flag disambiguates a token that also names a cask, so this can
    /// never touch the cask channel.
    ///
    /// In two parts, so a cancel can stop it while it downloads. First
    /// `prefetch`: brew's dry run and a `brew fetch` of what it lists, which a
    /// cancel interrupts as Ctrl-C would. Then the upgrade itself, the point of
    /// no return (`InstallCommit`): it finds its bottles downloaded and runs to
    /// its end. Callers that already confirmed a specific offer can suppress
    /// the dry run's automatic metadata refresh. The commit never refreshes.
    public func upgrade(
        formula name: String,
        refreshBeforeUpgrade: Bool = true,
        onOutput: @Sendable @escaping (String) -> Void
    ) async throws {
        let upgrade = ["upgrade", "--formula"]
        try await prefetch(upgrade, operands: [name], kind: "--formula",
                           refresh: refreshBeforeUpgrade, onOutput: onOutput)
        try await InstallCommit.run("brew upgrade") {
            try await self.run(upgrade + ["--", name], environment: ["HOMEBREW_NO_AUTO_UPDATE": "1"], onOutput: onOutput)
        }
    }

    /// What comes before an upgrade's commit, and a cancel stops:
    /// `brew <upgrade> --dry-run`, with the auto-update brew runs before any
    /// `upgrade`, then `brew fetch` of every package the dry run says it would
    /// upgrade or install (`packagesToFetch`). Both are interrupted as a
    /// terminal's Ctrl-C would (`.interruptChild`): brew's download queue stops
    /// its curl workers and leaves `.incomplete` files, never a package in the
    /// cache, and `brew update` rolls its repository back (Homebrew 7.0.9 and
    /// 7.0.10, `download_queue.rb` `cancel`, `cmd/update.sh`
    /// `reset_on_interrupt`). The auto-update's `brew update-report` has no
    /// handler of its own: a cancel landing there ends it as a terminal's
    /// Ctrl-C during `brew upgrade` would (`brew.rb`, `rescue Interrupt` →
    /// exit 130) — no more than that, and no worse. A cancel during the
    /// auto-update can still let the dry run itself run to its end before the
    /// call throws (`ChildProcess.interruptLadder`); no fetch or upgrade
    /// follows.
    ///
    /// Nothing here is needed for the upgrade to work: a dry run or fetch that
    /// fails is logged and the upgrade downloads what is missing itself, as it
    /// always did. Only a cancel ends it, by throwing `CancellationError`.
    private func prefetch(
        _ upgrade: [String],
        operands: [String] = [],
        kind: String,
        refresh: Bool = true,
        onOutput: @Sendable @escaping (String) -> Void
    ) async throws {
        // `--dry-run` goes before the `--` that keeps the names from being read as
        // options; after it, brew takes it for a name.
        let (plan, planText) = try await launch(
            upgrade + ["--dry-run"] + (operands.isEmpty ? [] : ["--"] + operands),
            environment: refresh ? [:] : ["HOMEBREW_NO_AUTO_UPDATE": "1"],
            onCancel: .interruptChild, onOutput: onOutput)
        guard plan.succeeded else {
            Log.install.notice("brew \(upgrade.joined(separator: " "), privacy: .public) --dry-run exited \(plan.terminationStatus, privacy: .public): nothing downloaded ahead")
            return
        }
        let packages = Self.packagesToFetch(dryRun: planText)
        guard !packages.isEmpty else { return }
        let (fetch, _) = try await launch(
            ["fetch", kind, "--"] + packages, environment: ["HOMEBREW_NO_AUTO_UPDATE": "1"],
            onCancel: .interruptChild, onOutput: onOutput)
        if !fetch.succeeded {
            Log.install.notice("brew fetch \(packages.joined(separator: " "), privacy: .public) exited \(fetch.terminationStatus, privacy: .public): the upgrade downloads what is missing")
        }
    }

    /// The packages a `brew upgrade --dry-run` says it would upgrade or install,
    /// in its order, each once.
    ///
    /// They are the lines under each `==> Would upgrade …` and
    /// `==> Would install …` heading, one package a line, as
    /// brew writes it: `name [old ->] new [(size)]`, the columns padded with
    /// spaces (Homebrew 7.0.10 `Formatter.version_changes` in
    /// `utils/formatter.rb`; 7.0.9 `Upgrade.format_upgrade_summary`, the same
    /// shape). The
    /// name is the formula's `full_specified_name`, which `brew fetch` takes.
    /// Lines under other headings — pinned packages, deprecated ones, core
    /// formulae that would build from source (listed above them already) — are
    /// not taken, nor a line not of that shape, so prose brew prints between
    /// sections is never read as a name.
    static func packagesToFetch(dryRun output: String) -> [String] {
        var names: [String] = []
        var inSection = false
        for raw in output.split(whereSeparator: \.isNewline) {
            let line = MASInstaller.stripANSI(String(raw))
            if line.hasPrefix("==> ") {
                let heading = line.dropFirst(4)
                inSection = heading.hasPrefix("Would upgrade ") || heading.hasPrefix("Would install ")
                continue
            }
            guard inSection else { continue }
            let fields = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let name = fields.first, Self.isVersionChangeLine(fields),
                  Self.isPackageName(name)
            else { continue }
            if !names.contains(name) { names.append(name) }
        }
        return names
    }

    /// `name new`, `name new (size)`, `name old -> new` or `name old -> new (size)`.
    private static func isVersionChangeLine(_ fields: [String]) -> Bool {
        let sized = fields.last.map { $0.hasPrefix("(") && $0.hasSuffix(")") } ?? false
        let core = sized ? fields.dropLast() : fields[...]
        switch core.count {
        case 2: return true
        case 4: return core[core.startIndex + 2] == "->"
        default: return false
        }
    }

    /// A formula or cask name, bare or `user/tap/name`.
    private static func isPackageName(_ s: String) -> Bool {
        let ns = s as NSString
        return packageNamePattern.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) != nil
    }

    private static let packageNamePattern = try! NSRegularExpression(
        pattern: #"^[A-Za-z0-9][A-Za-z0-9@+._-]*(?:/[A-Za-z0-9][A-Za-z0-9@+._-]*){0,2}$"#)

    /// Name of the formula a `brew upgrade` success line reports, or nil for any
    /// other line. brew prints exactly one such line per formula it finishes
    /// installing, so counting them tracks bulk progress.
    ///
    /// The line is `FormulaInstaller#summary`: `[<badge>  ]<keg>: <abv>[, built in …]`,
    /// e.g. `🍺  /opt/homebrew/Cellar/xz/5.8.4: 96 files, 2.7MB`. The badge is
    /// `HOMEBREW_INSTALL_BADGE` (any text) and is dropped under `HOMEBREW_NO_EMOJI`,
    /// so the prefix is not the discriminator. What is: the keg path followed
    /// directly by `: ` and a `Pathname#abv` size. Every other `abv` caller puts the
    /// size in parentheses instead — `brew cleanup`'s
    /// `Removing: <keg>... (96 files, 2.7MB)`, which follows a successful upgrade and
    /// used to count the same formula a second time, `Would remove: <keg> (…)`, and
    /// `Uninstalling <keg>... (…)`. (Homebrew 7.0.0 source; `abv` omits
    /// `N files, ` when the keg has a single file.)
    public static func pouredFormula(fromLine line: String) -> String? {
        let ns = line as NSString
        guard let match = pouredLinePattern.firstMatch(
            in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    private static let pouredLinePattern = try! NSRegularExpression(
        pattern: #"/Cellar/([^/\s]+)/[^/\s:]+: (?:[\d,]+ files, )?\d+(?:\.\d)?[KMG]?B(?:, built in .+)?\s*$"#)

    /// Update Homebrew itself (`brew update`), with the user's shell-exported
    /// `HOMEBREW_*` variables (`HomebrewSelfUpdateCheck.Outcome.environment`) so it
    /// updates the way their terminal would — e.g. to `main` rather than to a tag
    /// when `HOMEBREW_DEVELOPER` is set only in their shell.
    public func updateHomebrew(
        environment: [String: String],
        onOutput: @Sendable @escaping (String) -> Void
    ) async throws {
        try await run(["update"], environment: environment, onOutput: onOutput)
    }

    /// Shared streaming runner for the `brew upgrade …` / `brew update` variants above.
    ///
    /// Runs to completion if the caller is cancelled: this is brew replacing what
    /// is installed, and a SIGKILL halfway is worse than letting it finish (the
    /// `terminationHandler` wait it replaced was not cancellable either). Inside
    /// a commit, brew having run is the hand-over (`InstallCommit.handedOver`):
    /// a failed upgrade may still have poured some of what it was asked for.
    private func run(
        _ arguments: [String],
        environment extra: [String: String] = [:],
        onOutput: @Sendable @escaping (String) -> Void
    ) async throws {
        let (outcome, output) = try await launch(
            arguments, environment: extra, onCancel: .runToCompletion, onOutput: onOutput)
        InstallCommit.handedOver()
        guard outcome.succeeded else {
            throw BrewError.failed(code: outcome.terminationStatus, output: output)
        }
    }

    /// Spawn brew and stream its lines; a non-zero exit is returned, not thrown.
    private func launch(
        _ arguments: [String],
        environment extra: [String: String] = [:],
        onCancel: ChildProcess.Cancellation,
        onOutput: @Sendable @escaping (String) -> Void
    ) async throws -> (outcome: ChildProcess.Outcome, text: String) {
        guard let brew = brewPath() else { throw BrewError.brewNotFound }

        // Non-interactive so brew never blocks on a prompt we can't answer.
        // HOMEBREW_NO_AUTO_UPDATE is the caller's: a terminal `brew upgrade`
        // refreshes first, and so does the first brew an upgrade runs.
        var env = await LoginShellEnvironment.commandEnvironment()
        env.merge(extra) { _, user in user }
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["NONINTERACTIVE"] = "1"

        // Lines, not chunks, and until the output ends, not just the exit — see
        // `StreamedLines`.
        return try await StreamedLines.run(
            brew, arguments, environment: env, onCancel: onCancel, onOutput: onOutput)
    }
}
