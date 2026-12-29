# Engine Notes

Maintenance docs for "trim the core-path comments" work (issue #409). The
comment next to the code should carry only the **current contract / non-obvious
constraint / boundary / pointer to the test or design doc that backs it**.
Everything else — incident timelines, full measurements, arguments against a
rejected design — belongs here instead. One file per source file it explains,
named for the source file in kebab-case: `AppStorePageCache.swift` →
`app-store-page-cache.md`.

## What this directory is not

`/docs/*` is gitignored by default (see the repo's `.gitignore`) because most
of what lands under `docs/` is machine-specific inventory — which apps are
installed, which channel each one runs. `docs/engine-notes/` is carved out the
same way `docs/app-audits/` and `docs/update-manifest-families.md` are, and the
carve-out comes with the same condition: **no installed-app inventory lives
here either.** A dated measurement is fine to write down, but say plainly that
it is a one-time measurement, not a tracked metric — see the "measured
2026-09-05" note in `app-store-page-cache.md` §4.2 for the format, including
what to do when the number has already drifted once.

## Checklist for migrating a comment here

1. **Classify every comment block**: (a) current contract / non-obvious
   constraint / boundary → stays in the code, kept short; (b) incident
   timeline, full measurement, discussion of a rejected design → moves here;
   (c) no longer true → verify and rewrite, or delete and say why in the PR —
   never copy it across unchanged.
2. **Re-check every historical claim before moving it**, especially: the
   default check interval, TTL values, and anything that counts "N of this
   machine's X" — that shape is the one `scripts/check_prose_claims.py`
   exists to keep out of code comments (see its docstring), and moving it into
   a doc doesn't make an unverifiable count trustworthy, it just makes the
   "unverifiable" part honest. What can't be re-verified in this pass gets
   labeled "unverified, as written in the original" or "quoted from the prior
   comment, not re-measured" — never folded into the same sentence as a
   claim that was checked.
3. **Leave a way back in the code**: one line, this doc's path, and the
   section heading, so the next reader can find the full story instead of
   being told it doesn't matter.
4. **`grep` for other copies of the sentence you're about to move** — test
   files' own "why this test exists" comments, `.claude/skills/`, `.agents/`,
   READMEs. A test's own incident retelling does not have to be kept in sync
   (it is documenting the test, not the class), but say in the PR how many
   copies you found and why the ones you left alone were left alone.
5. **Run `scripts/check_prose_claims.py`** (wired into `make test`). It only
   catches one shape of stale claim (a machine-population count); passing it
   is not proof the rest of the comment is still accurate. `make test` also
   runs `scripts/check_engine_notes.py`, which checks a different thing: that
   every `docs/engine-notes/…md §N` pointer LEFT IN THE CODE (step 3) actually
   resolves — the target file exists, is tracked by git (not just sitting on
   your disk outside the `.gitignore` carve-out), the `§N` heading is really
   there, and this file itself is listed in the Index below. It cannot tell
   you whether the pointer's surrounding prose is still true — only that the
   thing it points at exists and is reachable by someone who isn't you.
6. **Add the new file to the Index below** — `check_engine_notes.py` fails
   the build if a tracked `.md` in this directory isn't listed there.
7. `make test`, open the PR, then follow the review flow in CLAUDE.md,
   「修 issue」, starting with `/code-review high` run in a fresh subagent — not
   in the session that wrote the PR. The flow is not restated here so the
   two cannot drift.

## Index

- [`cli-identity-roadmap.md`](cli-identity-roadmap.md) — Shared macOS and Linux CLI identity model, observation protocol, retention and acceptance milestones
- [`linux-readonly-cli-plan.md`](linux-readonly-cli-plan.md) — `DuoUpdaterCore/Sources/DuoUpdaterCore/RemoteLinux/RemoteLinuxClient.swift` and the Linux CLI read-only SSH protocol
- [`app-store-page-cache.md`](app-store-page-cache.md) — `DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/AppStorePageCache.swift`
- [`nsh-updates.md`](nsh-updates.md) — `NSHUpdateSource.swift` and `NSHDelta.swift`, feed selection, archive verification and incremental fallback
- [`sparkle-appcast-source.md`](sparkle-appcast-source.md) — `DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/SparkleAppcastSource.swift`, §1 how Foundation's `XMLParser` reports namespaces and why the appcast reader matches on (URI, local name) with a literal-prefix fallback
- [`pre-install-gate.md`](pre-install-gate.md) — `DuoUpdaterCore/Sources/DuoUpdaterCore/Engine/PreInstallGate.swift`
- [`homebrew-cask-catalog.md`](homebrew-cask-catalog.md) — `DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/HomebrewCaskCatalog.swift`
- [`opencode-check.md`](opencode-check.md) — `DuoUpdaterCore/Sources/DuoUpdaterCore/CLITools/OpencodeCheck.swift` (+ `OpencodeRelease.swift`, `OpencodeInstall.swift`): OpenCode 1 and OpenCode 2 are two lines — where each one's newest version lives (npm `opencode-ai` vs `opencode.ai/update/api/latest/cli/npm`), how the manual 1.x migration and same-major one-click updates work, and the two user-agent literals the scanner reads
- [`recipe-coding.md`](recipe-coding.md) — `DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/RecipeCoding.swift`: why recipes stay Swift (step 3 of the recipe refactor, 2026-09-15), the options and measurements, when to reopen, and the constraints a remote patch format would have
- [`self-updater-stash.md`](self-updater-stash.md) — `DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/SelfUpdaterStash.swift`: installing from an installer the app's own updater already downloaded — §1 the electron-updater layout and how to re-run the survey, §2 why the version gate carries the feature, §3 the attribution gate and the two copies that defeat every other check, §4 the dmg/pkg shapes left unimplemented and why, §5 what reading a version out of a zip costs, §6 what the substitution switches off, §7 why a refusal is logged louder than a skip, §8 the end-to-end run
- [`app-list-model.md`](app-list-model.md) — `App/Sources/AppListModel.swift`, migrated in slices: §1 the install path (`install` / `runInstall` / `GateHandle` / `performInstall`), §2 running-app detection (`armRunningAppsMonitor` / `refreshRunningApps` / `retry`), §3 channel-switch recheck (`recheckChannelSwitches` / `runChannelSwitchRecheck`), §4 the check round (`refresh` / `performRefresh`, the TestFlight sync helpers, the `elevationRequiredPaths` / `runtimeKeys` memos, `refreshLocal` / `performLocalRescan` / `refreshRow`)

- [`electron-blockmap.md`](electron-blockmap.md) — ZIP reconstruction, trust, bounded baselines, transport and VM evidence.
- [`signed-dmg-redirects.md`](signed-dmg-redirects.md) — Public gateway checks and downloaded releases for Comet, Foxmail and WhatsApp.
