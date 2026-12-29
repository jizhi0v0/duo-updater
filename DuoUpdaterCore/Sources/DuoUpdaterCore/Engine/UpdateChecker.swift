import Foundation

/// Orchestrates update checking across sources with bounded concurrency.
/// Sources are consulted in priority order; the first that returns a version
/// for an app wins. Network fan-out is capped so we don't open hundreds of
/// sockets at once.
public struct UpdateChecker: Sendable {

    private var installOffer: UpdateResult?

    /// Scope the clicked offer to one recheck, including its structured child tasks.
    public func checkingInstall(of offer: UpdateResult?) -> Self {
        var checker = self
        checker.installOffer = AutomaticInstall.active ? nil : offer
        return checker
    }

    public let sources: [any UpdateSource]
    public let maxConcurrency: Int
    public let brewFallback: BrewFallbackPolicy
    /// Reads an installed copy's Team ID for the brew-fallback signing check.
    /// A seam for tests; the default is the Security call gate 3 uses.
    let installedTeam: @Sendable (InstalledApp) async -> String?
    /// When set, Toolbox-managed apps are version-checked (live JetBrains API,
    /// falling back to Toolbox's local cache); the action stays "open Toolbox".
    /// When nil they're simply labelled managed without a version.
    public let toolbox: ToolboxSource?

    /// When set, TestFlight-managed apps are version-checked against TestFlight's
    /// local cache; the action stays "open TestFlight". When nil they're simply
    /// labelled `.testFlightManaged` without a version.
    public let testflight: TestFlightInventory?
    private let testFlightCompatibility: TestFlightCompatibility

    /// What TestFlight has *told the user about*, as a second witness to the store
    /// above. Only ever used to **refuse** an up-to-date verdict — see
    /// ``TestFlightAnnouncements``, whose absence proves nothing. nil turns the
    /// witness off and leaves every verdict exactly as it was.
    public let announcements: TestFlightAnnouncements?
    /// Whether this Mac is signed in to the App Store, which is what TestFlight
    /// signs in with (`AppStoreSignIn`); nil when unknown or not read this round.
    /// Needed beside the store's own tester signal because signing out of
    /// TestFlight does not rewrite the store until TestFlight next runs.
    public let appStoreSignedIn: Bool?

    /// The same store the GitHub source writes its channel proofs to. Held here
    /// so a check that FAILED can still label the row with what an earlier one
    /// proved; nil simply means no such memory (the default, and every app whose
    /// bundle can name its own channel is unaffected either way).
    public let channelStore: ResolvedChannelStore?

    public init(
        sources: [any UpdateSource],
        maxConcurrency: Int = 12,
        brewFallback: BrewFallbackPolicy = BrewFallbackPolicy(),
        toolbox: ToolboxSource? = nil,
        testflight: TestFlightInventory? = nil,
        testFlightCompatibility: TestFlightCompatibility = TestFlightCompatibility(),
        announcements: TestFlightAnnouncements? = nil,
        appStoreSignedIn: Bool? = nil,
        channelStore: ResolvedChannelStore? = nil,
        installedTeam: (@Sendable (InstalledApp) async -> String?)? = nil
    ) {
        self.brewFallback = brewFallback
        self.installedTeam = installedTeam ?? { app in
            let path = app.path
            return await offCooperativePool { try? SignatureVerifier.teamIdentifier(at: path) }
        }
        self.sources = sources
        self.maxConcurrency = max(1, maxConcurrency)
        self.toolbox = toolbox
        self.testflight = testflight
        self.testFlightCompatibility = testFlightCompatibility
        self.announcements = announcements
        self.appStoreSignedIn = appStoreSignedIn
        self.channelStore = channelStore
    }

    /// Check every app, returning results in the same order as the input.
    ///
    /// `freshening` is for the caller that is about to re-check exactly this
    /// array because the user insisted (or a channel switch was observed) and
    /// does not want a memoized answer standing in for a live one — see
    /// `AppListModel.recheckMany`. Default `false` is what every periodic
    /// sweep, the CLI, and the verify harness rely on: without it, every
    /// source's memo would be dropped on every ordinary check, which defeats
    /// the reason `AppStorePageCache` exists.
    public func check(_ apps: [InstalledApp], freshening: Bool = false) async -> [UpdateResult] {
        // Drop each source's memoized answer for exactly this array, before the
        // prewarm below.
        //
        // ⚠️ That ordering is defensive, NOT load-bearing today, and an earlier
        // version of this comment claimed otherwise ("prewarm would refill what
        // this just dropped"). It would not: the only source implementing
        // either hook fills a different store in each — `prewarm` populates
        // `AppStoreLookupCache` (batched iTunes lookups), `invalidateMemo`
        // clears `AppStorePageCache` (product-page scrapes). Swapping these two
        // statements is currently unobservable, and the mutation was run: all
        // tests stay green. It is written this way so that a source which one
        // day memoizes during `prewarm` doesn't refill what was just dropped —
        // and whoever adds one owes this a test.
        if freshening {
            for source in sources { await source.invalidateMemo(for: Self.apps(apps, visibleTo: source)) }
        }
        // Give every source a chance to do its cheaper-in-bulk work — e.g.
        // MacAppStoreSource batching iTunes lookups — before the per-app
        // fan-out below starts making the individual requests that work would
        // save. This is the one call site with the whole app list in hand at
        // once (a single-app recheck still arrives here as a one-element array,
        // so it still prewarms — for just that one app, same as any live
        // lookup would). Explicitly drained rather than left to `withTaskGroup`
        // to auto-await, so it's unambiguous that every source's `prewarm(_:)`
        // call has finished — not merely been scheduled — before the fan-out
        // begins. "Finished" describes the HOOK returning, not the batch's
        // network work: `MacAppStoreSource.prewarm` starts an unstructured
        // `Task` and returns as soon as that Task is registered with
        // `AppStoreLookupCache` — it does not await the Task itself, so this
        // await never depends on any iTunes response having arrived, whether
        // or not one happens to beat it back. The query that actually needs
        // a result — `lookup(bundleID:region:)`, via
        // `AppStoreLookupCache.awaitInFlight()` — is what waits for the
        // batch itself.
        await withTaskGroup(of: Void.self) { group in
            for source in sources {
                let visible = Self.apps(apps, visibleTo: source)
                group.addTask { await source.prewarm(visible) }
            }
            for await _ in group {}
        }

        var results = [UpdateResult?](repeating: nil, count: apps.count)

        await withTaskGroup(of: (Int, UpdateResult).self) { group in
            var next = 0
            var inFlight = 0

            func addTask(_ index: Int) {
                let app = apps[index]
                group.addTask {
                    (index, await self.check(app))
                }
            }

            // Prime the window.
            while next < apps.count && inFlight < maxConcurrency {
                addTask(next); next += 1; inFlight += 1
            }
            // Drain and refill. Stop scheduling new work once the enclosing task
            // is cancelled (e.g. a superseded refresh) so we don't run the whole
            // remaining fan-out to completion for results no one will use.
            while let (index, result) = await group.next() {
                results[index] = result
                inFlight -= 1
                if Task.isCancelled {
                    group.cancelAll()
                    continue  // keep draining in-flight tasks, schedule no more
                }
                if next < apps.count {
                    addTask(next); next += 1; inFlight += 1
                }
            }
        }

        // One write per pass, not one per proof: a pass proves a channel for at
        // most a couple of rows, and each is a line in a file nobody reads until
        // the next launch.
        //
        // Every production path lands here, including the one-row rechecks — they
        // go through `recheckMany`, which calls this array form with one element.
        // The single-app `check(_:)` is reached only from the loop above and from
        // the channel-verify harness, so no caller is left holding an unwritten
        // proof.
        await channelStore?.flush()

        return results.compactMap { $0 }
    }

    /// The rows a source is allowed to act on: the whole list, minus store
    /// copies for every source that declines them.
    ///
    /// The gate in `runSources` covers `latestVersion`, which is the path that
    /// can offer a user the wrong package. These two bulk hooks are the other
    /// way a source touches a row, and leaving them ungated would have left the
    /// property's promise — that a declining source does not act for a store
    /// copy — true of one path and false of the other. Nothing implements
    /// `prewarm` or `invalidateMemo` today except `MacAppStoreSource`, which
    /// answers store copies and so sees the list unchanged; this is here so the
    /// second one to implement either does not have to remember.
    private static func apps(_ apps: [InstalledApp], visibleTo source: any UpdateSource)
        -> [InstalledApp] {
        source.answersAppStoreCopies ? apps : apps.filter { !$0.isMASApp }
    }

    /// Check one app across all sources in priority order, then label the result
    /// with any channel an earlier check proved about this copy.
    ///
    /// The annotation is a separate step, and deliberately the LAST one, because
    /// the failure paths below all return `remote: nil` — the row that most needs
    /// its identity kept is the one that has no fresh evidence to carry it.
    ///
    /// Every request made along the way is filed against this app. This is the
    /// one place that knows both the app and the whole span of work done for it
    /// — a source may fetch a feed, follow a redirect and then probe a vendor
    /// endpoint, and all of it belongs here. Setting the attribution any deeper
    /// would mean threading an id through every update source.
    public func check(_ app: InstalledApp) async -> UpdateResult {
        await RequestAttribution.withApp(app.id) {
            var installedCaskToken: String?
            var result = await runSources(for: app, installedCaskToken: &installedCaskToken)
            result.caskChannel = app.followingCaskChannel(installedCaskToken).caskReleaseChannel
            if result.remote?.releaseChannel == nil,
               let proven = await channelStore?.channel(for: app) {
                result.provenChannel = proven
            }
            if result.hasUpdate {
                // Security calls block, so they hop (#351). A bundle whose
                // signature cannot be read fails gate 3 the same way.
                let path = app.path
                result.installedLacksTeamIdentifier = await offCooperativePool {
                    ((try? SignatureVerifier.teamIdentifier(at: path)) ?? nil) == nil
                }
            }
            return result
        }
    }

    private func runSources(for app: InstalledApp, installedCaskToken: inout String?) async -> UpdateResult {
        // JetBrains Toolbox owns its apps' updates end to end (some even ship a
        // Sparkle feed of their own, e.g. Air/Fleet). We never consult another
        // source for these — that would risk a cross-channel install. Instead we
        // read Toolbox's own local cache to show whether an update exists; the
        // action stays "open Toolbox". No data → just labelled managed.
        let label = "\(app.name) [\(app.bundleID ?? "no-bundle-id")] v\(app.shortVersion ?? "?")"
        Log.check.debug("check start: \(label, privacy: .public)")

        guard app.releaseChannel != .undetermined else {
            return UpdateResult(app: app, remote: nil, status: .unknown)
        }

        // The public QSpace Beta notes do not identify the bundle's build.
        // Leave that track with the vendor updater, including Brew-owned copies.
        if app.releaseChannel == .beta, app.recipeBundleID?.lowercased() == com_jinghaoshe_qspace_pro.bundleID {
            return UpdateResult(app: app, remote: nil, status: .unknown)
        }

        if app.isToolboxManaged && !app.prefersVendorProbeOverToolbox {
            if let verdict = await toolbox?.verdict(for: app) {
                let remote = RemoteVersion(
                    shortVersion: verdict.latestVersion,
                    // Carry the build id so the row can disambiguate a same-marketing
                    // EAP/nightly bump (2026.2 → 2026.2) by its build number.
                    version: verdict.latestBuild,
                    downloadURL: nil,
                    sourceName: "Toolbox",
                    requiresManualInstaller: true,
                    changelogURL: verdict.changelogURL)
                let status: UpdateStatus = verdict.hasUpdate
                    ? .updateAvailable(latest: verdict.latestVersion)
                    : .upToDate
                Log.check.info("\(label, privacy: .public): Toolbox → \(verdict.latestVersion, privacy: .public) (hasUpdate=\(verdict.hasUpdate, privacy: .public))")
                return UpdateResult(app: app, remote: remote, status: status)
            }
            Log.check.debug("\(label, privacy: .public): Toolbox-managed, no verdict")
            return UpdateResult(app: app, remote: nil, status: .toolboxManaged)
        }

        // TestFlight owns its betas' updates the same way Toolbox does. Never probe
        // another source (the App Store lookup would compare against the stable
        // track); read TestFlight's cached latest build instead. The action stays
        // "open TestFlight".
        if app.isTestFlightApp {
            // Signed out of the App Store, which TestFlight signs in with. The store
            // cannot say so yet — measured 2026-09-10, it keeps its signed-in shape,
            // offer rows and `ZISTESTER = 1` included, until TestFlight next runs — so
            // whatever it offers is not an offer to this Mac right now. nil (unknown,
            // or not read this round) leaves the verdict to the store.
            if appStoreSignedIn == false {
                Log.check.info("""
                    \(label, privacy: .public): this Mac is not signed in to the App \
                    Store, which TestFlight signs in with — the store cannot bound it
                    """)
                return UpdateResult(app: app, remote: nil, status: .testFlightManaged)
            }

            // The store knows which betas the signed-in account is testing, and this
            // is not one of them: signed out, a different Apple Account, or testing
            // stopped. What is left for it is not an offer — an installed build
            // survives as a placeholder (`TestFlightInventory.readTesters`) — so the
            // store cannot bound this app, and `.upToDate` is exactly the answer it
            // must not give. nil means the signal is off and leaves every verdict as
            // it was.
            if testflight?.isTesting(bundleID: app.bundleID) == false {
                Log.check.info("""
                    \(label, privacy: .public): the signed-in TestFlight account is not \
                    testing this beta — the store cannot bound it
                    """)
                return UpdateResult(app: app, remote: nil, status: .testFlightManaged)
            }

            // Which platform's rows may answer for this bundle: `testFlightLatest`,
            // shared with the staleness scan that decides whether to ask TestFlight
            // to sync (`TestFlightSyncPolicy`). See there for why the split lives in
            // this type rather than in the inventory.
            let known = testflight.flatMap { Self.testFlightLatest(for: app, in: $0) }
            if let latest = known {
                let installedBuild = app.buildVersion ?? ""
                // An installed build NEWER than anything the database holds says
                // something about the DATABASE, not about the app: whatever else is
                // true, its "latest" is not an upper bound for this bundle. That
                // rules out `.upToDate`, which is precisely the answer that claims it
                // is one — and it rules it out without anyone having to pick a
                // staleness threshold.
                //
                // It happens because the database is written by TestFlight.app and by
                // nothing else — not by the push that announces a build, not by the
                // background install that lands one. Measured 2026-09-09 on a Mac
                // whose TestFlight had not been opened since July: TestFlight itself
                // had installed APTV 319 the day before and said so in a notification,
                // while the store still held only 300/301/304, and this branch called
                // that up to date. ScreenCam on the same machine was the second case.
                //
                // A build can also expire out of the store while staying on disk,
                // which produces the same comparison with a database nobody would
                // call stale. This does not try to tell the two apart: the answer we
                // are entitled to give is the same either way, and a guess about
                // which one it is would be a claim we cannot support.
                // Both verdicts compare `VersionSide` pairs, not bare build strings,
                // because that is the scale the inventory now RANKS on. Mixing the
                // two is not academic: probed on this branch with mac rows
                // (1.0, 500) and (2.0, 1) — a major version that restarts build
                // numbering, which TestFlight allows since build uniqueness is per
                // marketing version — the ranking correctly picked 2.0, then a
                // build-only `isNewer("500", "1")` read that as "the database
                // cannot bound this app" and the row swallowed the update
                // (`status = testFlightManaged`, remote nil).
                // The comparison itself is `testFlightVerdict`, which a rescan runs
                // too (`ScanRowAssembly.merged`), so the two compare the same way.
                // The gates above and the witness below are the check's alone.
                let verdict = Self.testFlightVerdict(
                    installed: app, latestShortVersion: latest.latestShortVersion,
                    latestBuild: latest.latestBuild)
                if verdict == .testFlightManaged {
                    Log.check.info("""
                        \(label, privacy: .public): TestFlight database holds \
                        \(latest.latestBuild, privacy: .public) but \
                        \(installedBuild, privacy: .public) is installed — it cannot \
                        bound this app, so no up-to-date verdict
                        """)
                    // `remote: nil` for the same reason the no-cache branch below
                    // passes nil: a version we have just called unusable must not be
                    // the one the row shows.
                    return UpdateResult(app: app, remote: nil, status: .testFlightManaged)
                }
                let hasUpdate = verdict != .upToDate
                // Second witness, and it can only ever take the up-to-date verdict
                // away. TestFlight announced a build whose id outruns everything this
                // store holds, so — exactly as above — whatever else is true, the
                // store's "latest" is not an upper bound for this bundle.
                //
                // Only on the `!hasUpdate` side: when the store already knows about
                // an update there is nothing to refuse, and replacing a concrete
                // version with "TestFlight manages this" would throw information away
                // in order to say something weaker.
                if !hasUpdate,
                   announcements?.isBehind(testflight?.frontier(forBundleID: app.bundleID)) == true {
                    Log.check.info("""
                        \(label, privacy: .public): TestFlight announced a build newer \
                        than anything its database holds — it cannot bound this app, \
                        so no up-to-date verdict
                        """)
                    // `remote: nil` for the same reason as the branch above: a version
                    // we have just called unusable must not be the one the row shows.
                    return UpdateResult(app: app, remote: nil, status: .testFlightManaged)
                }
                if hasUpdate, app.isiOSAppOnMac {
                    guard let buildID = latest.latestBuildID,
                          let frontier = testflight?.frontier(forBundleID: app.bundleID),
                          let compatible = await testFlightCompatibility.compatible(with: .init(
                            appID: frontier.adamID, buildID: buildID, bundleID: latest.bundleID,
                            shortVersion: latest.latestShortVersion, version: latest.latestBuild, platform: "ios"))
                    else {
                        // A version row proves a newer iOS build exists, not that
                        // this Mac may install it. In particular, an expired session
                        // must not turn a compatibility refusal back into an update.
                        return UpdateResult(app: app, remote: nil, status: .testFlightManaged)
                    }
                    if !compatible {
                        Log.check.info("\(label, privacy: .public): TestFlight build \(latest.latestBuild, privacy: .public) is incompatible with this Mac")
                        return UpdateResult(app: app, remote: nil, status: .testFlightIncompatible)
                    }
                }
                // The label is `testFlightVerdict`'s: the marketing version alone,
                // even when it did not move — see there for why baking the build in
                // hid the installed one.
                let remote = RemoteVersion(
                    shortVersion: latest.latestShortVersion,
                    version: latest.latestBuild,
                    downloadURL: nil,
                    sourceName: "TestFlight",
                    requiresManualInstaller: true)
                Log.check.info("\(label, privacy: .public): TestFlight → \(latest.latestBuild, privacy: .public) (hasUpdate=\(hasUpdate, privacy: .public))")
                return UpdateResult(app: app, remote: remote, status: verdict)
            }
            Log.check.debug("\(label, privacy: .public): TestFlight-managed, no cached build")
            return UpdateResult(app: app, remote: nil, status: .testFlightManaged)
        }

        // Setapp owns the copies its catalogue names, the way Toolbox and
        // TestFlight own theirs: Setapp's client is the installer, and the
        // `SUFeedURL` such a build still carries is dead configuration (the
        // bundle ships no Sparkle at all — measured 2026-11-03). So only the
        // Setapp source is asked, and its failure is this row's failed check —
        // not a miss that hands the row to Sparkle and re-offers the vendor's
        // direct-edition download. Returning before the loop is what makes that
        // terminal; reporting `.error` (with its transient flag) is what keeps
        // the failure visible and retryable instead of reading "up to date".
        if SetappCatalogSource.owns(app),
           let setapp = sources.compactMap({ $0 as? SetappCatalogSource }).first {
            do {
                if let remote = try await setapp.latestVersion(for: app) {
                    let status = Self.evaluate(installed: app, remote: remote)
                    Log.check.info("\(label, privacy: .public): Setapp → \(remote.displayVersion ?? "?", privacy: .public) [\(String(describing: status), privacy: .public)]")
                    return UpdateResult(app: app, remote: remote, status: status)
                }
            } catch let refused as OSWindowRefused {
                // Not a failure: Setapp read its own answer and every release it
                // publishes needs a newer macOS. Say that, don't show a checkmark.
                Log.check.info("\(label, privacy: .public): Setapp refused for this macOS: \(refused.refusal.logDescription, privacy: .public)")
                return UpdateResult(app: app, remote: nil, status: .outsideOSWindow(refused.refusal))
            } catch {
                Log.check.error("\(label, privacy: .public): Setapp catalogue failed: \(error.localizedDescription, privacy: .public)")
                var failed = UpdateResult(app: app, remote: nil, status: .error(error.localizedDescription))
                failed.failureIsTransient = CheckFailureRules.isTransientNetworkError(error)
                return failed
            }
        }

        // Suite members keep their own app rows, but the registered suite is
        // the only update unit. Resolve this before source priority: a member's
        // Sparkle/vendor feed must not split that package into several installs.
        if !app.isMASApp {
            do {
                for source in sources {
                    let owner: String?
                    if let homebrew = source as? HomebrewCaskSource {
                        owner = try await homebrew.suiteOwner(of: app)
                    } else if let tap = source as? ThirdPartyCaskSource {
                        owner = try await tap.suiteOwner(of: app)
                    } else { continue }
                    if let owner {
                        var managed = UpdateResult(app: app, remote: nil, status: .homebrewSuiteManaged(cask: owner))
                        managed.homebrewSourceIdentifier = owner
                        return managed
                    }
                }
            } catch {
                return UpdateResult(app: app, remote: nil, status: .error(error.localizedDescription))
            }
        }

        var lastError: String?
        // Whether ANY source failed transiently, not just the last one: a feed that
        // timed out may answer on a retry even when a later source's 404 is the
        // error the row shows (`UpdateResult.failureIsTransient`).
        var failedTransiently = false
        // The first source whose newest release the vendor refused for this macOS.
        // First, because sources are in priority order and the row should name the
        // refusal of the source it would otherwise have trusted.
        var refusal: OSWindowRefusal?

        // One line for the row, not one per silenced source. `VendorProbeSource`
        // learned this: a per-source line for sources that were never going to
        // touch the row "reads as if a recipe had been declined", and here it
        // would be every store app times every declining source, every round.
        if app.isMASApp {
            let silenced = sources.filter { !$0.answersAppStoreCopies }.count
            if silenced > 0 {
                Log.check.debug("\(label, privacy: .public): \(silenced, privacy: .public) non-store sources silenced, the store owns this copy")
            }
        }

        var brewAnswer: UpdateResult?
        var sourceApp = app
        // A refusal recorded against this same copy: what it covers is skipped.
        var heldRefusal: BrewFallbackPolicy.SigningRefusal?
        // Read once, and only for a brew copy that may check other sources.
        var team: String??
        func installedTeamOnce() async -> String? {
            if let team { return team }
            let read = await installedTeam(app)
            team = .some(read)
            return read
        }
        for source in sources {
            // A store copy is answered by the store, or by nobody. Source ordering
            // is not enough on its own: this loop falls through on a THROWN error
            // as well as on a miss.
            //
            // The evidence, the retraction that goes with it, and why the default
            // is false live in ONE place — `UpdateSource.answersAppStoreCopies`.
            // Deliberately not restated here: the first version of this comment
            // did restate it, and the two halves immediately disagreed, which is
            // the failure this whole change is about.
            if app.isMASApp, !source.answersAppStoreCopies { continue }
            // These installer handoffs are for direct copies. Keep identified
            // casks on their existing path even when Brew permits fallback.
            if brewAnswer != nil, source is VendorProbeSource,
               let bundleID = app.bundleID?.lowercased(),
               [com_backblaze_Backblaze.bundleID.lowercased(), PrivateInternetAccessChannel.bundleID,
                com_objective_see_blockblock_helper.bundleID,
                org_openvanilla_inputmethod_McBopomofo.bundleID.lowercased()].contains(bundleID) {
                continue
            }
            do {
                guard var remote = try await source.latestVersion(for: sourceApp) else {
                    Log.check.debug("\(label, privacy: .public): \(source.name, privacy: .public) miss")
                    continue  // source doesn't apply; try the next one
                }
                if brewAnswer == nil, let installOffer {
                    remote = VendorPackageOffer.select(for: app, offered: installOffer, fresh: remote)
                }
                // Brew said "up to date" against its own record of this copy; a
                // source asked after it reads the same bundle, and has to compare
                // against the same record or it re-offers what brew installed.
                if remote.homebrewRecordedVersion == nil {
                    remote.homebrewRecordedVersion = brewAnswer?.remote?.homebrewRecordedVersion
                }
                // Brew answered (or declared `:latest`) and other sources were
                // allowed: one whose build is visibly signed by someone else is
                // skipped, since gate 3 would refuse it at install.
                if brewAnswer != nil,
                   BrewFallbackPolicy.signingDiffers(installedTeam: await installedTeamOnce(), remote: remote) {
                    Log.check.info("\(label, privacy: .public): \(source.name, privacy: .public) skipped — its build is signed differently from this Homebrew copy")
                    brewAnswer?.brewFallbackWithheldForSigning = true
                    continue
                }
                // Refused at install before, and still the same copy: that release
                // (or an older one) is skipped; a newer one gets another try, so a
                // vendor's one-off signing mistake does not hold the copy forever.
                if brewAnswer != nil, let held = heldRefusal, BrewFallbackPolicy.refusalCovers(held, remote) {
                    Log.check.info("\(label, privacy: .public): \(source.name, privacy: .public) skipped — \(remote.displayVersion ?? "?", privacy: .public) is not newer than the release refused for its signature (\(held.version, privacy: .public))")
                    brewAnswer?.brewFallbackWithheldForSigning = true
                    continue
                }
                let status = Self.evaluate(installed: app, remote: remote)
                Log.check.info("\(label, privacy: .public): \(source.name, privacy: .public) → \(remote.displayVersion ?? "?", privacy: .public) [\(String(describing: status), privacy: .public)]")
                if !(source is ElectronManifestSource) {
                    await ElectronManifestSource.supersede(for: app)
                }
                var result = UpdateResult(app: app, remote: remote, status: status)
                result.homebrewSourceIdentifier = brewAnswer?.homebrewSourceIdentifier
                result.homebrewSelfUpdating = brewAnswer?.homebrewSelfUpdating ?? false
                if source.name == "Homebrew" {
                    installedCaskToken = remote.installedCaskToken
                    let key = InstallPreferenceKey.key(for: app)
                    // A copy that opts into a vendor track can use that feed
                    // even when the stable cask has an update of its own.
                    let bundleID = app.bundleID?.lowercased()
                    let followsSelectedBeta = remote.offeredChannel == .stable
                        && BrewFallbackPolicy.followsSelectedBeta(app, cask: remote.sourceIdentifier)
                    let followsPublicTestTrack = app.channelIsAuthoritative && (
                        (bundleID == com_fournova_Tower3.bundleID.lowercased()
                            && remote.sourceIdentifier == "tower" && app.releaseChannel == .beta)
                        || (bundleID == com_omnigroup_OmniDiskSweeper.bundleID.lowercased()
                            && remote.sourceIdentifier == "omnidisksweeper" && app.releaseChannel == .preview))
                    let followsSelfUpdatingChannel = remote.homebrewSelfUpdating
                        && ((bundleID == ClaudeDesktopChannel.bundleID && app.releaseChannel == .latest)
                            || (bundleID == DockerDesktopChannel.bundleID && app.releaseChannel == .nightly)
                            || followsPublicTestTrack)
                    let followsVendorChannel = followsSelectedBeta
                        || (remote.offeredChannel == .stable && followsSelfUpdatingChannel)
                    // A self-updating cask can advertise a separate new generation.
                    // Keep checking the installed generation's own update feed
                    // when this copy allows non-Brew checks.
                    let offersManualMigration = remote.homebrewSelfUpdating && result.manualMajorUpgradePage != nil
                    let allowsOtherSources = brewFallback.checksOtherSources(
                        key, selfUpdating: remote.homebrewSelfUpdating, followsAppChannel: followsSelectedBeta)
                    // A source that proves the cask's own track can only fall
                    // through to vendor sources that would check the same track.
                    let matchesCaskChannel = remote.releaseChannel.map { $0 == app.releaseChannel } ?? true
                    let checksOtherSources = allowsOtherSources && matchesCaskChannel
                        && (status == .upToDate || followsVendorChannel || offersManualMigration)
                    if checksOtherSources && followsVendorChannel {
                        result = UpdateResult(app: app, remote: nil, status: .unknown)
                    }
                    result.homebrewSourceIdentifier = remote.sourceIdentifier
                    result.homebrewSelfUpdating = remote.homebrewSelfUpdating
                    if checksOtherSources {
                        if let refusal = brewFallback.signingRefusals[key],
                           refusal.team == BrewFallbackPolicy.signingStamp(team: await installedTeamOnce()) {
                            heldRefusal = refusal
                        }
                        sourceApp = app.followingCaskChannel(installedCaskToken, proven: await channelStore?.channel(for: app))
                        brewAnswer = result
                        continue
                    }
                }
                if status == .upToDate, let brewAnswer, brewAnswer.manualMajorUpgradePage != nil {
                    return brewAnswer
                }
                return result
            } catch let unversioned as ThirdPartyCaskSource.Unversioned {
                // A readable `:latest` cask is not a failed tap, nor proof that
                // this copy is current. Keep its owner and the normal fallback
                // signing checks while respecting the copy's source choice.
                var result = UpdateResult(app: app, remote: nil, status: .error(unversioned.localizedDescription))
                installedCaskToken = unversioned.installedToken
                result.homebrewSourceIdentifier = unversioned.cask
                result.homebrewSelfUpdating = unversioned.selfUpdating
                let key = InstallPreferenceKey.key(for: app)
                guard brewFallback.checksOtherSources(key, selfUpdating: unversioned.selfUpdating) else { return result }
                if let refusal = brewFallback.signingRefusals[key],
                   refusal.team == BrewFallbackPolicy.signingStamp(team: await installedTeamOnce()) {
                    heldRefusal = refusal
                }
                sourceApp = app.followingCaskChannel(installedCaskToken, proven: await channelStore?.channel(for: app))
                brewAnswer = result
                continue
            } catch let unsupported as HomebrewInstaller.UnsupportedPrefix {
                // A proven foreign owner is not permission to replace the app
                // through this process's preferred Brew or an unrelated source.
                return UpdateResult(app: app, remote: nil, status: .error(unsupported.localizedDescription))
            } catch let unavailable as ThirdPartyCaskSource.Unavailable {
                // A known package owner failing is not permission for GitHub or
                // another feed to replace its installed copy.
                return UpdateResult(app: app, remote: nil, status: .error(unavailable.localizedDescription))
            } catch let refused as OSWindowRefused {
                // Not a failure — the source read the vendor's answer. Still a miss
                // for THIS source, so the next one is asked, exactly as a nil would
                // be: whatever it answers is what this loop has always done with a
                // later source's answer.
                //
                // The refusal is only news when the refused release would have been
                // an update. A copy already on that build (the Mac moved to a macOS
                // the vendor has not caught up with) or past it (a lagging feed, or
                // an abandoned one capped at an old macOS) is told nothing by it,
                // and saying "won't offer it" about a release it has or has outgrown
                // is false. Same `evaluate` an answer goes through, so the version
                // rules — build namespaces, lineage, marketing direction — exist once.
                var release = refused.release
                if release.homebrewRecordedVersion == nil {
                    release.homebrewRecordedVersion = brewAnswer?.remote?.homebrewRecordedVersion
                }
                guard case .updateAvailable = Self.evaluate(installed: app, remote: release) else {
                    Log.check.debug("\(label, privacy: .public): \(source.name, privacy: .public) refused a release that is not newer than this copy — a miss")
                    continue
                }
                // A release already refused for its signature is not news either.
                if brewAnswer != nil, let held = heldRefusal, BrewFallbackPolicy.refusalCovers(held, refused.release) {
                    brewAnswer?.brewFallbackWithheldForSigning = true
                    continue
                }
                Log.check.info("\(label, privacy: .public): \(source.name, privacy: .public) refused for this macOS: \(refused.refusal.logDescription, privacy: .public)")
                if refusal == nil { refusal = refused.refusal }
                continue
            } catch {
                if let brew = source as? HomebrewCaskSource, await brew.ownsInstalledPath(app) {
                    var failed = UpdateResult(app: app, remote: nil, status: .error(error.localizedDescription))
                    failed.failureIsTransient = CheckFailureRules.isTransientNetworkError(error)
                    return failed
                }
                lastError = error.localizedDescription
                if CheckFailureRules.isTransientNetworkError(error) { failedTransiently = true }
                Log.check.error("\(label, privacy: .public): \(source.name, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                continue
            }
        }

        // A proven manual migration remains actionable even when the optional
        // installed-generation check failed. The ordinary Brew fallback still
        // yields to a downstream error or compatibility refusal.
        if let brewAnswer, (lastError == nil && refusal == nil) || brewAnswer.manualMajorUpgradePage != nil {
            return brewAnswer
        }

        // A Toolbox-managed row outranks a failed read, and only this one does.
        //
        // Toolbox is the *installer* for these apps; the only reason a source ran at
        // all is `prefersVendorProbeOverToolbox` — Android Studio Canary/Beta, where
        // we borrow the vendor probe for a version Toolbox's own cache reports
        // unreliably. The action is "open Toolbox" either way, and it is valid
        // whether or not that borrowed read came back. Reporting `.error` instead
        // takes the Toolbox button off the row and offers a Retry for a version
        // number, which is the one thing the user does not need in order to act.
        // (Before vendor probes threw, this arrived as a nil and landed on
        // `.toolboxManaged` below — this keeps that.)
        //
        // Deliberately NOT extended to `.appStoreManaged`/`.testFlightManaged`.
        //
        // A MAS row that reaches `.error` was answered by nobody and failed
        // somewhere real: the gate at the top of the loop means the only source
        // that ran for it was `MacAppStoreSource` — the lookup for the app the
        // store DOES own. That is not a *borrowed* read the way Toolbox's is; it
        // IS this row's update check, so a failure has to read as a failed check.
        // Painting it "Managed by the App Store" would show the user the same row
        // they get when the store is quietly keeping the app current.
        //
        // True by construction of the gate PLUS the registry: it stops holding the
        // moment a second source declares `answersAppStoreCopies`.
        // `SourceStorePolicyTests.exactlyOneSourceAnswersStoreCopies` is what makes
        // that loud, and is the thing to read before changing this paragraph.
        //
        // It used to be an inventory of which sources happened to carry
        // `guard !app.isMASApp`, kept accurate by hand and re-checked whenever a
        // source was added. It was wrong three times, and the third time is the
        // instructive one.
        //
        //  1. It named one source when three could run.
        //  2. The commit that fixed that cited "Keka is a store copy carrying a
        //     `SUFeedURL`" as the worked example.
        //  3. The commit that "corrected" THAT replaced it with "Keka is
        //     Developer ID-signed with no `_MASReceipt`, so `isMASApp` was false
        //     for it under the very same derivation both then and now."
        //
        // Measured 2026-09-12, two Macs, same app at the same version 1.6.7:
        // one has `/Applications/Keka.app/Contents/_MASReceipt/receipt` (dated
        // 2026-07-01, `Authority=Apple Mac OS Application Signing`) AND
        // `SUFeedURL = https://u.keka.io`; the other is
        // `Authority=Developer ID Application: Jorge Garcia Armero` with no
        // receipt. So (2) was true of one machine and (3) of the other, and each
        // was written down as a fact about the app.
        //
        // Whether a given copy is a store copy is not a property of the app.
        // Keka, WhatsApp and CotEditor all ship both ways, so no sentence of the
        // form "app X is/isn't a store copy" can be checked by anyone but the
        // person running it — which is exactly why this paragraph no longer rests
        // on one. `SourceStorePolicyTests.exactlyOneSourceAnswersStoreCopies`
        // does, and it is derived from the registry rather than from a machine.
        //
        // TestFlight returns before the loop and never gets here at all.

        // A vendor's refusal outranks a failed read, for the same kind of reason
        // Toolbox does: it is a fact the row can state, and `.error` would take it
        // off the row in favour of a Retry. The refusal came from a source that
        // READ its answer; the failure is some other source that could not. A
        // retry that later succeeds still wins — any source that answers returns
        // from the loop above before either of these is looked at.
        //
        // Below Toolbox, though: Toolbox installs those apps, and a borrowed
        // vendor read that the vendor refused changes nothing about "open Toolbox".
        //
        // Accepted cost: a later source that failed transiently might have
        // answered with a build, and the row now shows the refusal instead of a
        // Retry. That build would not have been checked against the vendor's
        // window either — no other source reads it — so the Retry could as easily
        // have offered the very release the vendor refused.
        if let refusal, !app.isToolboxManaged {
            Log.check.info("\(label, privacy: .public): no source offered a release for this macOS → outsideOSWindow")
            var refused = UpdateResult(app: app, remote: nil, status: .outsideOSWindow(refusal))
            // Brew answered first: the row is still a brew copy, for its menu and
            // for the Settings default's re-check.
            refused.homebrewSourceIdentifier = brewAnswer?.homebrewSourceIdentifier
            refused.homebrewSelfUpdating = brewAnswer?.homebrewSelfUpdating ?? false
            refused.brewFallbackWithheldForSigning = brewAnswer?.brewFallbackWithheldForSigning ?? false
            return refused
        }
        if let lastError, !app.isToolboxManaged {
            Log.check.error("\(label, privacy: .public): all sources exhausted, last error → .error(\(lastError, privacy: .public))")
            var failed = UpdateResult(app: app, remote: nil, status: .error(lastError))
            failed.failureIsTransient = failedTransiently
            failed.homebrewSourceIdentifier = brewAnswer?.homebrewSourceIdentifier
            failed.homebrewSelfUpdating = brewAnswer?.homebrewSelfUpdating ?? false
            failed.brewFallbackWithheldForSigning = brewAnswer?.brewFallbackWithheldForSigning ?? false
            return failed
        }
        if let lastError {
            Log.check.error("\(label, privacy: .public): \(lastError, privacy: .public) — Toolbox owns this app, reporting it as managed")
        }
        // Apps whose updates a known channel already owns aren't "unknown" —
        // they're managed elsewhere. Toolbox takes precedence over the store flag
        // (a JetBrains IDE is never a MAS app, but be explicit about ordering).
        let status: UpdateStatus
        if app.isToolboxManaged {
            status = .toolboxManaged
        } else if app.isTestFlightApp {
            status = .testFlightManaged
        } else if app.isMASApp {
            status = .appStoreManaged
        } else {
            status = .unknown
        }
        // "nothing applied" for an ordinary row; for a store row the non-store
        // sources were not inapplicable, they were forbidden — the line above says
        // how many.
        Log.check.info("\(label, privacy: .public): no source answered → \(String(describing: status), privacy: .public)")
        return UpdateResult(app: app, remote: nil, status: status)
    }

    /// Re-derive a Toolbox row's status without a network call, for the same
    /// background-rescan path as `evaluate` — which a Toolbox row can't use, since
    /// its verdict is a Toolbox build compare, not a compare against the on-disk
    /// `shortVersion` (marketing for the IDEs, a divergent runtime track for
    /// Air/Fleet). Toolbox installs its apps itself, between our checks, and the
    /// rescan that picks up the new bundle would otherwise leave the cached
    /// "update available" standing beside it — the row reading "262.132.21 →
    /// 262.132.21" until the next check. `state.json` settles that offline: both
    /// sides here are Toolbox build ids in one namespace (`toolboxInstalledBuild`
    /// is its `buildNumber`; `remote.version` carries the verdict's `latestBuild`).
    ///
    /// One-way by design — it can only settle a row to up-to-date, never raise an
    /// update. The verdict is the only thing that accounts for pins, channels and
    /// retained older majors, none of which a bare build compare reproduces, so
    /// anything short of "the installed build caught up" keeps `cached`.
    public static func evaluateToolbox(
        cached: UpdateStatus, installed: InstalledApp, remote: RemoteVersion
    ) -> UpdateStatus {
        guard let installedBuild = installed.toolboxInstalledBuild,
              let latestBuild = remote.version,
              !VersionComparator.isNewer(latestBuild, than: installedBuild)
        else { return cached }
        return .upToDate
    }

    /// Decide whether `remote` is newer than what's installed. Prefer comparing
    /// build versions (Sparkle's canonical key) when both sides have one; fall
    /// back to the marketing version otherwise.
    ///
    /// A build that says "newer" is not on its own evidence of DIRECTION, so where
    /// the source has stated that its marketing string is the bundle's own
    /// (`RemoteVersion.marketingMatchesBundle`) a build-based verdict is refused
    /// when the marketing version says backwards — see the block comment below
    /// and #368.
    ///
    /// Public so a UI layer can cheaply RE-evaluate a freshly-rescanned app
    /// against an already-fetched remote (no network) — e.g. to notice an app
    /// updated itself in the background.
    ///
    /// ⚠️ Deliberately asks NOTHING about this Mac — no OS floor, no architecture.
    /// A vendor's macOS floor is applied where the candidate is CHOSEN (see
    /// `SparkleAppcastSource.usableItems`, `XcodeReleasesSource.offer`,
    /// `AlcoveUpdateSource.remote(from:token:osVersion:)`), never here, for two
    /// reasons. It keeps this function a pure comparison of two versions, which is
    /// what every one of its ~60 tests assumes — a host-dependent branch in here
    /// makes each of those tests measure the machine it runs on unless it
    /// remembers to pin an OS, and nothing enforces remembering. And the answer a
    /// refusal deserves ("your Mac is too old for the new version") is a ROW
    /// STATE: settling it to `.upToDate` here would draw a plain checkmark, a
    /// second answer for a condition `AppStoreGate.needsNewerMacOS` renders for the
    /// store route and `.outsideOSWindow` renders for a feed or probe that states
    /// its window (#634). `check(_:)` does use this function on a refused release
    /// — but only to ask whether it would have been an update, which is still a
    /// pure comparison of two versions.
    public static func evaluate(
        installed: InstalledApp, remote: RemoteVersion
    ) -> UpdateStatus {
        if remote.sourceName == NSHUpdateSource.sourceName {
            guard let raw = remote.shortVersion, let offered = NSHVersion(raw),
                  let local = installed.shortVersion, let current = NSHVersion(local) else { return .unknown }
            return offered > current ? .updateAvailable(latest: raw) : .upToDate
        }
        if let version = remote.noOfferForInstalledVersion {
            return installed.shortVersion == version ? .upToDate : .unknown
        }
        if comparesMarketingBeforeBuild(installed: installed, remote: remote) {
            // These builds distinguish releases within a marketing version.
            return VersionComparator.isNewer(remote.versionSide, than: installed.versionSide)
                ? .updateAvailable(latest: remote.versionSide.text(withBuild: true)) : .upToDate
        }
        if remote.sourceName == "Homebrew" {
            if remote.homebrewPinned { return .upToDate }
            // A verified WeChat appcast build takes precedence over the opaque
            // packaging suffix, even when only that suffix changed in Brew.
            if remote.version == nil, !remote.requiresManualInstaller,
               let latest = remote.homebrewCaskVersion,
               let recorded = remote.homebrewInstalledCaskVersion,
               latest != recorded,
               latest.split(whereSeparator: { $0 == "," || $0 == ":" }).first
                == recorded.split(whereSeparator: { $0 == "," || $0 == ":" }).first {
                // Only a Brew route can act on an opaque suffix-only change.
                // Package installation and the app's own updater leave Brew's
                // record behind, so ordinary marketing changes must still use
                // the actual bundle comparison below.
                if !VersionComparator.isMarketingDowngrade(
                    offered: remote.shortVersion, from: installed.shortVersion) {
                    return .updateAvailable(latest: remote.displayVersion ?? latest)
                }
                return .upToDate
            }
        }
        // Build ids with no order of their own (commit hashes) are ordered by the
        // vendor's published lineage and by nothing else: every branch below ends
        // in `VersionComparator`, which on two hashes is a coin flip (see
        // `BuildLineage`).
        //
        // A pair the lineage cannot place is a check that FAILED, not an app nothing
        // covers: "up to date" would be a guess, "update available" would offer a
        // build whose direction nobody knows, and `.unknown` renders as "no source
        // covers this app" (`RowActionState`) — false for an app whose source just
        // answered. The live cause is a copy that updated itself to a build newer
        // than the lineage this remote carries; the next check reads a lineage that
        // lists it, which is what the failed check's Retry is for.
        if let lineage = remote.buildLineage {
            // Same rule as the vendor-namespace check below, asked first: without
            // this the pair would fall back to marketing strings, which a head
            // lineage cannot place and a head track freezes across builds.
            if remote.buildNamespace == .vendor, remote.version != nil,
               installed.vendorBuildVersion == nil {
                return .unknown
            }
            guard let pair = remote.lineageComparands(
                installedMarketing: installed.shortVersion,
                installedBuild: installed.buildVersion(in: remote.buildNamespace))
            else { return .unknown }
            switch lineage.isNewer(pair.remote, than: pair.installed) {
            case .some(true):
                if lineage.unlistedIsOlder, Self.headIsNotAhead(installed: installed, remote: remote) {
                    return .upToDate
                }
                return .updateAvailable(latest: remote.displayVersion ?? pair.remote)
            case .some(false): return .upToDate
            case .none:
                return .error("The vendor's release history does not place \(pair.installed) "
                    + "against \(pair.remote), so whether this copy is current cannot be told "
                    + "— check again.")
            }
        }

        // A remote build stated in the VENDOR's namespace can only be compared
        // against the vendor's own value. Falling back to the marketing branch
        // here would be the failure this namespace exists to prevent: for a
        // Firefox beta the marketing string is frozen at "155.0" for the whole
        // cycle, so the fallback answers "up to date" every time and looks like a
        // working check. Say we cannot tell instead.
        if remote.buildNamespace == .vendor, remote.version != nil,
           installed.vendorBuildVersion == nil {
            return .unknown
        }

        // Prefer comparing build versions (Sparkle's canonical key) when both
        // sides have one.
        if let rv = remote.version, let iv = installed.buildVersion(in: remote.buildNamespace) {
            // JetBrains stamps CFBundleVersion with a product-code prefix
            // ("IU-262.6653.22") while a vendor build id is bare ("262.7132.23").
            // Strip a leading "<LETTERS>-" run from both so they compare in one
            // namespace — otherwise the tokenizer ranks the bare side above the
            // prefixed one unconditionally (a text run sorts below a number), which
            // would show a perpetual phantom update even right after installing.
            guard (installed.releaseChannel == .beta && com_dbx_app.isSameBaseBetaTarget(installed: installed, remote: remote))
                    || VersionComparator.isNewer(Self.normalizedBuild(rv), than: Self.normalizedBuild(iv))
            else { return .upToDate }

            // The build says newer. Ask the marketing version whether that means
            // FORWARD, but only where the source has stated its string is the
            // bundle's own (`marketingMatchesBundle`) — a build number moving is
            // not, by itself, evidence of direction.
            //
            // A vendor whose builds run monotonically ACROSS two trains hands a
            // prerelease copy a stable build that is numerically newer and three
            // releases older, and every gate downstream passes it: the package is
            // the vendor's, signed, notarized, and the only downgrade guard in the
            // repo (`SignatureVerifier.verifyNoArchitectureDowngrade`) is about
            // architecture. Measured on coteditor.com/appcast.xml, 2026-09-06: a
            // copy on 7.1.0-beta.3 (build 840) whose build the vendor has trimmed
            // out of the feed falls back to the default channel and is offered
            // 7.0.9 (build 843). Installing it also ends the beta train — the copy
            // then matches the STABLE item, so the channel inference reads it
            // `.stable` from then on. See #368.
            //
            // Deliberately one-way: this can only settle a row to `.upToDate`,
            // never raise an update, so the worst it can do to a source that
            // states the flag wrongly is stop offering — never install something
            // it should not have. The remote still travels with the row, so the
            // version readout, the release notes and the timeline are unaffected.
            if remote.marketingMatchesBundle,
               VersionComparator.isMarketingDowngrade(
                   offered: remote.shortVersion, from: installed.shortVersion) {
                return .upToDate
            }
            return .updateAvailable(latest: remote.displayVersion ?? rv)
        }

        // Otherwise fall back to the marketing (short) version.
        //
        // A brew copy whose bundle names an older version than the one Homebrew
        // records installed is compared as Homebrew's record here (WezTerm's
        // bundle says 0.1.0 in every build). Here and nowhere above: the build
        // and lineage branches keep the bundle's own marketing string, because
        // their marketing checks (`isMarketingDowngrade`, the lineage pair) are
        // about direction, and a raised string would turn a real build update
        // into "up to date". In `evaluate` rather than the source, so every
        // caller that re-evaluates a kept remote reads the copy the same way.
        let installed = installed.comparedWithHomebrewRecord(remote.homebrewRecordedVersion)
        guard let rs = remote.shortVersion, let labelled = installed.shortVersion else {
            return .unknown
        }
        // The scanner names Xcode "<marketing> (<ProductBuildVersion>)" so two
        // Xcodes side by side can be told apart (`AppScanner`): a label, not a
        // version. Compared as one, the App Store's "27.0.1" read as older than
        // "27.0 (27A266a)" — the third parts are 1 and 27 — so a store point
        // release of Xcode showed as up to date. Only Xcode is named that way, so
        // only Xcode's label is taken back to its marketing version.
        let isv: String
        if installed.bundleID == AppScanner.xcodeBundleID {
            isv = UpdateResult.droppingTrailingBuild(labelled, build: installed.buildVersion)
        } else if installed.bundleID == re_rizin_cutter.bundleID,
                  remote.sourceName == "GitHub" || remote.sourceName == "Homebrew",
                  let version = re_rizin_cutter.upstreamVersion(from: labelled) {
            // Cutter compares the three numeric components. Both stable and
            // RC bundles append build metadata to that same version.
            isv = version
        } else {
            isv = labelled
        }
        if !VersionComparator.isNewer(rs, than: isv) {
            return .upToDate
        }

        // The remote looks newer by marketing version alone — but some vendors
        // fold the build INTO the version string: Oray reports "16.5.0.30757"
        // while the installed bundle splits it into short "16.5.0" + build
        // "30757". Those two name the SAME release, so recognise that one shape
        // and settle the row to current; otherwise it shows a perpetual "update"
        // even right after a successful install.
        //
        // The test is equality with the folded form, not "the remote is no newer
        // than it". The looser test read the fabricated `short + "." + build` tail
        // as a version component, and a build number is a large integer: installed
        // short "12.10" + build "282987" fabricates "12.10.282987", which outranks
        // every real "12.10.x" the vendor can ship. Every source that reports no
        // separate build (Homebrew, GitHub, the App Store, Electron, most vendor
        // probes) reaches this line, so every app whose marketing version has
        // fewer components than its build has digits had its hotfixes swallowed —
        // an ordinary shape, not a rare one. Equality cannot do that: it fires only
        // when the remote IS the folded pair.
        //
        // The two shapes are not otherwise separable: "12.10" + "282987" against
        // "12.10.1" and "16.5.0" + "30757" against "16.5.0.29000" are the same
        // string problem, so a folded remote naming an OLDER build than the one on
        // disk now reads as an update instead of being suppressed. That direction
        // is the one to fail in — it offers the vendor's currently published
        // package to a copy that is ahead of it, which is visible and recoverable,
        // where the other direction hid real updates silently.
        // Equality is still not enough on its own when the installed build is a
        // small hand-stamped constant. Anki stamps `CFBundleVersion` as a literal
        // "1" for every build, so short "26.8" + build "1" folds to exactly
        // "26.8.1" and the vendor's real 26.8.1 patch matched the folded form —
        // the same hidden hotfix in miniature.
        //
        // So: a floor. A vendor folds its build into the version string BECAUSE
        // the build is a large monotonic counter (Oray's 30757); a one- or
        // two-digit `CFBundleVersion` is a constant somebody typed, not something
        // anyone folds. Three digits is a judgment call, not a measured universal
        // — it is chosen to clear Anki's "1" and every constant of that kind while
        // leaving real counters alone, and a vendor who genuinely folds a 99 would
        // be offered a re-install of the version it is already on, which is the
        // harmless direction. `buildIsFoldableCounter` measures that by string, so
        // a build too wide for `Int64` stays foldable.
        if let build = installed.buildVersion, !build.contains("."), !isv.hasSuffix(build),
           Self.buildIsFoldableCounter(build) {
            let combined = "\(isv).\(build)"
            if VersionComparator.compare(rs, combined) == .orderedSame {
                return .upToDate
            }
        }

        return .updateAvailable(latest: remote.displayVersion ?? rs)
    }

    /// Whether a build number is big enough to be the kind of counter a vendor
    /// folds into its version string: ASCII digits only, and at least three of
    /// them once leading zeros are off.
    ///
    /// Measured by string, not by `Int(build)`, for the same reason
    /// `VersionComparator`'s tokenizer keeps digit runs as strings: an epoch-ms
    /// or concatenated build overflows `Int64`, and `Int(build)` answering nil
    /// there would silently switch fold recognition OFF for exactly the vendors
    /// whose builds are largest. Stripping leading zeros first matches that
    /// tokenizer's own normalisation, so "007" is the counter 7, not a 3-digit one.
    static func buildIsFoldableCounter(_ build: String) -> Bool {
        guard !build.isEmpty, build.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        return build.drop(while: { $0 == "0" }).count >= 3
    }

    /// Whether a head lineage's "newer" must be withheld (see `BuildLineage.head`).
    ///
    /// The head claim is only "this is the newest build of the track"; it says
    /// nothing about a copy the track does not list, which is also how a copy from
    /// a DIFFERENT line looks. Two facts the claim cannot supply decide it:
    /// - a lower marketing version is never offered — Blender's release-candidate
    ///   track can be headed by an older line's candidate (4.5.15 RC) while the
    ///   installed copy is a newer line's (5.2.1 RC);
    /// - a head published before this copy was built is not newer than it. This
    ///   is a precaution, not a failure anyone has seen: it covers a listing that
    ///   lagged a build already downloaded from the vendor's own page, or a copy
    ///   built locally from a newer commit. Only when both dates are known; the
    ///   commit already differs.
    static func headIsNotAhead(installed: InstalledApp, remote: RemoteVersion) -> Bool {
        if let offered = remote.shortVersion, let current = installed.shortVersion,
           VersionComparator.isNewer(current, than: offered) {
            return true
        }
        if let published = remote.publishedAt, let built = installed.vendorBuildDate,
           published <= built {
            return true
        }
        return false
    }

    private static func comparesMarketingBeforeBuild(installed: InstalledApp, remote: RemoteVersion) -> Bool {
        remote.sourceName == "Vendor"
            && (installed.bundleID == app_uniclipboard_desktop.bundleID
                || installed.bundleID == com_tencent_yuanbao.bundleID
                || installed.bundleID == dev_kdrag0n_MacVirt.bundleID
                || (installed.bundleID == me_saffer_sill_mac.bundleID && installed.releaseChannel == .nightly))
    }

    /// Compare the installed bundle with the attempted offer. An unreadable
    /// version is unknown. The live feed may have moved to the next release.
    public static func reachedInstallTarget(installed: InstalledApp, remote offer: RemoteVersion?) -> Bool? {
        guard let offer else { return nil }
        if com_dbx_app.isSameBaseBetaTarget(installed: installed, remote: offer) { return false }
        let installedBuild = installed.buildVersion(in: offer.buildNamespace)
        let marketingFirst = comparesMarketingBeforeBuild(installed: installed, remote: offer)
        if marketingFirst, let target = offer.shortVersion {
            guard let actual = installed.shortVersion,
                  let order = installMarketingOrder(actual, target, installedBuild: installedBuild,
                                                   targetBuild: offer.version) else { return nil }
            if order != .orderedSame { return order == .orderedDescending }
        }

        if let targetBuild = offer.version, offer.buildLineage == nil {
            guard let installedBuild else { return nil }
            if VersionComparator.compare(normalizedBuild(installedBuild), normalizedBuild(targetBuild)) == .orderedAscending {
                return false
            }
        } else {
            // Opaque builds use the source's lineage. Marketing-only offers use
            // the same normalization as the update checker.
            switch evaluate(installed: installed, remote: offer) {
            case .updateAvailable: return false
            case .upToDate: break
            default: return nil
            }
        }

        guard !marketingFirst, offer.marketingMatchesBundle, let target = offer.shortVersion else { return true }
        guard let actual = installed.shortVersion,
              let order = installMarketingOrder(actual, target, installedBuild: installedBuild,
                                               targetBuild: offer.version) else { return nil }
        return order != .orderedAscending
    }

    private static func installMarketingOrder(
        _ installed: String, _ target: String, installedBuild: String?, targetBuild: String?
    ) -> ComparisonResult? {
        let actual = UpdateResult.droppingTrailingBuild(installed, build: installedBuild, allowUnspaced: true)
        let expected = UpdateResult.droppingTrailingBuild(target, build: targetBuild, allowUnspaced: true)
        if actual == expected { return .orderedSame }
        // Space-separated release qualifiers are ordered by the tokenizer.
        // Other spaced labels can contain dates or hashes with no version order.
        let spacedVersion = #/[vV]?[0-9]+(?:\.[0-9]+)* +(alpha|beta|rc|release|nightly)(?:[ .-]?[0-9]+)?/#.ignoresCase()
        func comparableLabel(_ label: String) -> String? {
            if label.wholeMatch(of: spacedVersion) != nil { return label.lowercased() }
            return VersionComparator.comparableMarketingVersion(label)
        }
        guard let actual = comparableLabel(actual), let expected = comparableLabel(expected) else { return nil }
        return VersionComparator.compare(actual, expected)
    }

    /// Drop a leading product-code run like "IU-"/"AI-" from a build number so a
    /// prefixed CFBundleVersion ("IU-262.6653.22") compares against a bare vendor
    /// build ("262.7132.23"). Plain builds ("45830", "262.7132.23", "1.2.3-beta")
    /// pass through untouched — only a pure-letter segment before the first hyphen
    /// is treated as a prefix.
    static func normalizedBuild(_ build: String) -> String {
        guard let dash = build.firstIndex(of: "-"), dash != build.startIndex,
              build[..<dash].allSatisfy(\.isLetter) else { return build }
        return String(build[build.index(after: dash)...])
    }
}
