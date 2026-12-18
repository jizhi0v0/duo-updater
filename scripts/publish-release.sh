#!/usr/bin/env bash
#
# Build, notarize, and publish a GitHub Release, and update the Sparkle appcast
# the app updates itself from.
#
# Both live in this repository. They used to live in a separate binary-only repo,
# which existed only because the source was private; RELEASE_REPO still overrides
# the target if you want them somewhere else.
#
# Usage:
#   NOTARYTOOL_PROFILE=duoupdater-notary make release
#   TAG=v0.1.1 TITLE="DuoUpdater 0.1.1" NOTARYTOOL_PROFILE=duoupdater-notary scripts/publish-release.sh
#
# Or, with the artifact built on a hosted Mac so anyone can tie it to this source:
#
#   1. Run .github/workflows/release-build.yml on the commit being released
#      (Actions → Release build → Run workflow, or `gh workflow run`).
#   2. CI_RUN_ID=<that run's id> make release
#
# That skips the local build entirely and takes the workflow's artifact, but only
# after checking its SLSA provenance came from THAT workflow in THIS repository,
# on a hosted runner — and then re-applying notarize.sh's signing gates by hand,
# since notarize.sh did not run. No notary profile is needed on this path; the
# Sparkle EdDSA key still is, which is the whole reason publishing stays here.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_YML="$REPO_ROOT/App/project.yml"
DIST_DIR="${DIST_DIR:-$REPO_ROOT/dist}"
RELEASE_REPO="${RELEASE_REPO:-jizhi0v0/duo-updater}"
FINAL_ZIP="${FINAL_ZIP:-$DIST_DIR/DuoUpdater-notarized.zip}"
# Where notarize.sh leaves the dSYM of the build it zipped. Exported so the two
# scripts agree on it when this one runs notarize.sh.
export DSYM_ZIP="${DSYM_ZIP:-$(dirname "$FINAL_ZIP")/DuoUpdater-dSYM.zip}"
# Per checkout and private, as in notarize.sh (which must resolve the same path).
DERIVED_DATA="${DERIVED_DATA:-$(python3 "$REPO_ROOT/scripts/derived_data_path.py" notary "$REPO_ROOT")}"
SKIP_NOTARIZE="${SKIP_NOTARIZE:-0}"
RELEASE_NOTES_FILE="${RELEASE_NOTES_FILE:-}"
DRAFT_RELEASE="${DRAFT_RELEASE:-0}"
PRERELEASE="${PRERELEASE:-0}"
LATEST_RELEASE="${LATEST_RELEASE:-1}"
# Stable remains the default. A beta is a public GitHub prerelease and an
# explicitly tagged Sparkle channel item, never an untagged stable update.
RELEASE_CHANNEL="${RELEASE_CHANNEL:-stable}"
case "$RELEASE_CHANNEL" in
    stable) ;;
    beta) PRERELEASE=1; LATEST_RELEASE=0 ;;
    *) printf 'Unsupported RELEASE_CHANNEL: %s\n' "$RELEASE_CHANNEL" >&2; exit 1 ;;
esac
SPARKLE_KEY_ACCOUNT="${SPARKLE_KEY_ACCOUNT:-ed25519}"

say() { printf '\033[1;34m→ %s\033[0m\n' "$*"; }
die() { printf '\033[1;31m✗ %s\033[0m\n' "$*" >&2; exit 1; }

command -v gh >/dev/null || die "gh not found"
command -v python3 >/dev/null || die "python3 not found"
command -v git >/dev/null || die "git not found"
command -v mktemp >/dev/null || die "mktemp not found"

gh repo view "$RELEASE_REPO" >/dev/null 2>&1 || die "release repo $RELEASE_REPO does not exist or is not accessible"
[ -f "$PROJECT_YML" ] || die "missing project file: $PROJECT_YML"

# Both keys appear once per target in project.yml, and the whole release turns
# on the build number, so a half-done bump must not be readable as a decision.
# `re.search` took the first match and said nothing: bump only the second
# occurrence and the build check below compares the STALE number against the
# feed and refuses; bump only the first and it passes on a number the app may
# not carry (the zip check later is the only thing that catches that).
read_project_setting() {
    PROJECT_YML="$PROJECT_YML" SETTING="$1" python3 - <<'PY'
import os, pathlib, re, sys
text = pathlib.Path(os.environ["PROJECT_YML"]).read_text()
setting = os.environ["SETTING"]
found = re.findall(r'%s:\s*"([^"]+)"' % re.escape(setting), text)
if not found:
    sys.exit(f"no {setting} in the project file")
if len(set(found)) != 1:
    sys.exit(
        f"{setting} disagrees with itself: {', '.join(found)}\n"
        f"  All occurrences must be bumped together.")
print(found[0])
PY
}

version="$(read_project_setting MARKETING_VERSION)" \
    || die "failed to read MARKETING_VERSION from $PROJECT_YML"
build="$(read_project_setting CURRENT_PROJECT_VERSION)" \
    || die "failed to read CURRENT_PROJECT_VERSION from $PROJECT_YML"

TAG="${TAG:-v$version}"
TITLE="${TITLE:-DuoUpdater $version}"
source_channel="$(plutil -extract DuoReleaseChannel raw "$REPO_ROOT/App/Info.plist" 2>/dev/null || true)"
[ "$source_channel" = "$RELEASE_CHANNEL" ] || die "App/Info.plist DuoReleaseChannel ($source_channel) does not match RELEASE_CHANNEL=$RELEASE_CHANNEL. Commit the intended build channel before building."
ASSET_ZIP="$DIST_DIR/DuoUpdater-$version-macos.zip"
DSYM_ASSET="$DIST_DIR/DuoUpdater-$version-dSYM.zip"
AUTO_NOTES="$DIST_DIR/release-notes-$TAG.md"
DOWNLOAD_PREFIX="https://github.com/$RELEASE_REPO/releases/download/$TAG/"
RELEASE_PAGE_URL="https://github.com/$RELEASE_REPO/releases/tag/$TAG"

# The shipped binary is stripped, so the dSYM is the only thing that turns a
# crash or hang report from it back into function names — and only the dSYM of
# that exact build: they pair by UUID, and a rebuild produces a different one.
# Refuse a release whose dSYM is missing or belongs to another build; publishing
# it would make every report from that version unreadable, permanently.
check_dsym_matches() {
    local app_zip="$1" dsym_zip="$2" tmp bin_uuid dsym_uuid
    [ -f "$dsym_zip" ] || die "no dSYM at $dsym_zip — the release would ship unsymbolicatable"
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/duo-dsym-check.XXXXXX")"
    ditto -x -k "$app_zip" "$tmp/app" || { rm -rf "$tmp"; die "could not unpack $app_zip"; }
    ditto -x -k "$dsym_zip" "$tmp/dsym" || { rm -rf "$tmp"; die "could not unpack $dsym_zip"; }
    bin_uuid="$(dwarfdump --uuid "$tmp"/app/*.app/Contents/MacOS/DuoUpdater 2>/dev/null | awk '{print $2}')"
    dsym_uuid="$(dwarfdump --uuid "$tmp"/dsym/*.dSYM 2>/dev/null | awk '{print $2}')"
    rm -rf "$tmp"
    [ -n "$bin_uuid" ] && [ "$bin_uuid" = "$dsym_uuid" ] \
        || die "dSYM UUID ($dsym_uuid) does not match the binary in $app_zip ($bin_uuid)"
    printf '   %s\n' "$bin_uuid"
}

find_generate_appcast() {
    local candidate
    while IFS= read -r candidate; do
        [ -x "$candidate" ] && { printf '%s\n' "$candidate"; return 0; }
    done < <(find "$DERIVED_DATA/SourcePackages" -path '*/Sparkle/bin/generate_appcast' -type f 2>/dev/null | sort)
    return 1
}

# The same binary, but resolving Sparkle into $DERIVED_DATA first if it is not
# there yet. Sets GENERATE_APPCAST.
#
# Two of this script's three paths never run a local build — CI_RUN_ID takes the
# workflow's artifact, SKIP_NOTARIZE reuses the zip already on disk — and
# `notarize.sh`, which does build, is the only thing that ever filled
# $DERIVED_DATA. So both of those paths worked only for as long as SOME earlier
# build's derived data happened to still be lying around, and broke the moment
# /tmp was cleaned. That is not a rare event here: CLAUDE.md records 19G of these
# caches needing a sweep. 0.3.86 hit it (#371).
#
# Resolving is cheap and needs no compile — Sparkle ships `generate_appcast` as a
# BINARY artifact, so `-resolvePackageDependencies` is enough. Measured on a
# fresh derived data directory: 8.5s, and the binary lands at
# SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast.
#
# A global, not stdout, deliberately: `die` from inside a command substitution
# would exit the SUBSHELL, and the caller would report its own generic message
# instead of the one that says what actually failed.
GENERATE_APPCAST=""
ensure_generate_appcast() {
    local why=""
    if GENERATE_APPCAST="$(find_generate_appcast)"; then
        # Present is not the same as CURRENT. This directory outlives Sparkle
        # version bumps, and resolving only when the binary is ABSENT would keep
        # generating the feed with the tool from whatever Sparkle we used to
        # depend on — on the CI_RUN_ID path, where nothing else resolves, for as
        # long as /tmp survives. `App/project.yml` is where the dependency is
        # pinned, so it being newer than the tool is the signal; same `-nt`
        # idiom as `app-tests.sh`. Re-resolving warm costs 1.4s.
        [ "$REPO_ROOT/App/project.yml" -nt "$GENERATE_APPCAST" ] || return 0
        why="is older than App/project.yml"
    else
        why="is not in $DERIVED_DATA"
    fi

    say "Sparkle's generate_appcast $why — resolving package dependencies"
    # Checked here rather than with the other `command -v` calls at the top: the
    # CI_RUN_ID path has no other use for xcodegen, and demanding it up front
    # would fail runs that never need it.
    # The pinned, hash-verified XcodeGen rather than the one on PATH: this resolve
    # feeds the binary that runs next with the Sparkle EdDSA key in reach.
    XCODEGEN="$("$REPO_ROOT/scripts/pinned-xcodegen.sh")" \
        || die "could not get the pinned xcodegen (needed to resolve Sparkle into $DERIVED_DATA)"
    command -v xcodebuild >/dev/null \
        || die "xcodebuild not found (needed to resolve Sparkle into $DERIVED_DATA)"
    # Exported before xcodegen for the reason install.sh, notarize.sh and
    # row-state-gallery.sh all do it: without it the generated project gets an
    # EMPTY DEVELOPMENT_TEAM, which does not fail here — it fails the next
    # `make install`, somewhere else entirely.
    export DUO_TEAM_ID="${DUO_TEAM_ID:-RS59HDH7Y3}"
    ( cd "$REPO_ROOT/App" && "$XCODEGEN" generate >/dev/null ) \
        || die "xcodegen generate failed — cannot resolve Sparkle into $DERIVED_DATA"
    # This binary is run next with the Sparkle EdDSA key in reach (`--account`
    # below), so it must come from the revision recorded in App/Package.resolved,
    # not from wherever the Sparkle tag points today. Xcode reads the pins from
    # the workspace inside the generated project, which xcodegen just recreated
    # without them — put the committed file there, and refuse to move off it.
    [ -f "$REPO_ROOT/App/Package.resolved" ] \
        || die "App/Package.resolved is missing — it pins the Sparkle revision generate_appcast comes from"
    resolved_dir="$REPO_ROOT/App/DuoUpdater.xcodeproj/project.xcworkspace/xcshareddata/swiftpm"
    mkdir -p "$resolved_dir" \
        && cp "$REPO_ROOT/App/Package.resolved" "$resolved_dir/Package.resolved" \
        || die "could not install App/Package.resolved into the generated project"
    xcodebuild -project "$REPO_ROOT/App/DuoUpdater.xcodeproj" \
               -scheme DuoUpdater \
               -derivedDataPath "$DERIVED_DATA" \
               -onlyUsePackageVersionsFromResolvedFile \
               -resolvePackageDependencies >/dev/null \
        || die "could not resolve package dependencies into $DERIVED_DATA"

    GENERATE_APPCAST="$(find_generate_appcast)" \
        || die "Sparkle generate_appcast is still missing under $DERIVED_DATA/SourcePackages
  after resolving package dependencies. Sparkle ships it as a binary artifact under
  SourcePackages/artifacts/sparkle/Sparkle/bin/ — check that App/project.yml still
  depends on Sparkle."
}

# Maximum entries the feed keeps, per branch point.
#
# Passed explicitly because the check below has to know exactly when an entry
# rolling off the end is legitimate, and a cap inferred from "how many there
# happen to be" is not a cap, it is a guess. Note this is a real change, not a
# restatement: `generate_appcast --help` gives the default as 3, which is why the
# published feed has held three items. Five keeps a little more history.
APPCAST_MAX_VERSIONS=5

# Scratch directories for the appcast work. Deliberately file-scope, and cleaned
# on EXIT rather than RETURN: the appcast is now prepared in one function and
# pushed by another, and `die` exits the process without ever unwinding a RETURN
# trap — so a failed check used to leak exactly the directories you want to open.
appcast_clone_dir=""
appcast_notes_root=""
appcast_archives_dir=""
cleanup_appcast_dirs() {
    local rc=$?
    if [ "$rc" != "0" ] && [ -n "$appcast_clone_dir" ]; then
        printf '  left for inspection: %s %s\n' "$appcast_clone_dir" "$appcast_archives_dir" >&2
        return
    fi
    [ -n "$appcast_clone_dir" ] && rm -rf "$appcast_clone_dir"
    [ -n "$appcast_archives_dir" ] && rm -rf "$appcast_archives_dir"
    return 0
}
trap cleanup_appcast_dirs EXIT

# Build the new appcast and check it, WITHOUT publishing anything.
#
# Called before the GitHub Release is created. It used to run after, so every
# way this can refuse — and it has several — left a live release with no feed
# entry behind it. Nothing here touches the outside world: the clone is
# throwaway and the push is `push_sparkle_appcast`'s job.
prepare_sparkle_appcast() {
    local generate_appcast sparkle_notes setting value

    # Was: find, and on failure blame SKIP_NOTARIZE. The blame was wrong on the
    # path that actually hit this — CI_RUN_ID, which does not read SKIP_NOTARIZE
    # at all — so the suggested remedy did nothing (#371). Now it just makes the
    # dependency appear.
    ensure_generate_appcast
    generate_appcast="$GENERATE_APPCAST"

    appcast_clone_dir="$(mktemp -d "${TMPDIR:-/tmp}/duo-updater-appcast-clone.XXXXXX")"
    appcast_archives_dir="$(mktemp -d "${TMPDIR:-/tmp}/duo-updater-appcast.XXXXXX")"

    # A throwaway shallow clone, even though this is now the same repository the
    # script is running from. Committing the appcast into the working tree would
    # mean the release touches whatever branch happens to be checked out and
    # whatever is uncommitted beside it; a clone keeps publishing independent of
    # the state of your checkout.
    say "Cloning $RELEASE_REPO to update Sparkle appcast"
    gh repo clone "$RELEASE_REPO" "$appcast_clone_dir" -- --depth 1 >/dev/null
    # main may contain translations published after this build was cut. Read
    # from the same snapshot that will receive the feed PR. A distribution-only
    # repository has no source notes, so it uses the build checkout.
    appcast_notes_root="$REPO_ROOT"
    if [ -f "$appcast_clone_dir/CHANGELOG.md" ]; then
        appcast_notes_root="$appcast_clone_dir"
    fi
    python3 "$REPO_ROOT/scripts/self_changelog.py" "$appcast_notes_root" "$version" \
        --check-file "$RELEASE_NOTES_FILE" \
        --publish-to "$appcast_clone_dir/changelog/published"

    # Carry this repo's commit identity into the clone. A fresh clone otherwise
    # falls back to the global config, which is how the 0.3.18 appcast push was
    # rejected by GitHub's "block pushes that expose my email" setting while the
    # release itself had already gone out: the working repo used a noreply
    # address, the throwaway clone did not.
    for setting in user.name user.email; do
        value="$(git -C "$REPO_ROOT" config --get "$setting" || true)"
        [ -n "$value" ] && git -C "$appcast_clone_dir" config "$setting" "$value"
    done

    cp "$ASSET_ZIP" "$appcast_archives_dir/"
    # Past archives alongside the new one, so `generate_appcast` can cut binary
    # patches (`--maximum-deltas`, default 5). With only the new zip present there
    # is nothing to diff against and the feed ships full downloads forever, which
    # is what it did until now: 11 MB per release where the patch from the previous
    # build is under 400 KB.
    #
    # The count is one more than the delta cap: the tool needs the new build plus
    # the five it can cut patches from. Anything older would be copied, diffed, and
    # then dropped by the cap.
    #
    # This makes `generate_appcast` rewrite the items for those older builds too,
    # not just the new one. That is safe only while these archives are byte-for-byte
    # what was published — `check_signatures_unchanged` (run below, before anything
    # is pushed) refuses the feed if any already-published item's signature moved,
    # which is exactly what a locally rebuilt zip would cause.
    # Where those past archives come from. NOT `dirname "$ASSET_ZIP"`, which is this
    # checkout's own `dist/` — a per-worktree directory that a fresh worktree has
    # never written to. 0.3.84 was released from one and shipped with **no deltas at
    # all**: `Appcast: 1 archives available` (the new zip alone), a feed that is
    # internally consistent, zero errors, and every existing user downloading 12.6 MB
    # instead of the 692 KB patch. The published assets are the only copy that is
    # guaranteed to be byte-for-byte what shipped anyway, so ask GitHub for them and
    # keep them in one cache that does not move with the checkout.
    local cache_dir asset_dir tag_list archive_name cached count
    cache_dir="${DUO_RELEASE_ARCHIVE_CACHE:-$HOME/Library/Caches/duo-updater/release-archives}"
    mkdir -p "$cache_dir"

    # Seed from this checkout's dist/ when it happens to have them: free, and it keeps
    # working with no network for anyone who has just built several releases in a row.
    asset_dir="$(dirname "$ASSET_ZIP")"
    for archive in "$asset_dir"/DuoUpdater-*-macos.zip; do
        [ -f "$archive" ] && cp -n "$archive" "$cache_dir/" 2>/dev/null || true
    done

    # Then fill the gaps from the releases themselves. `--maximum-deltas` is 5, so the
    # tool wants the new build plus the five before it; anything older is copied,
    # diffed and then dropped by the cap.
    tag_list="$(gh release list --repo "$RELEASE_REPO" --limit 50 --json tagName,isDraft,isPrerelease \
        --jq ".[] | select(.isDraft == false and .isPrerelease == $([ "$RELEASE_CHANNEL" = beta ] && echo true || echo false)) | .tagName" 2>/dev/null || true)"
    # `while read`, not `for tag in $tag_list`: word-splitting an unquoted variable is
    # a shell-dependent behaviour (zsh does not split by default), and this loop going
    # around once with all eight tags glued together fails exactly the way the bug it
    # fixes did — a name that matches nothing, a download that quietly does nothing.
    while IFS= read -r tag; do
        [ -z "$tag" ] && continue
        [ "$tag" = "$TAG" ] && continue
        archive_name="DuoUpdater-${tag#v}-macos.zip"
        [ -f "$cache_dir/$archive_name" ] && continue
        say "Appcast: fetching $archive_name for delta generation"
        gh release download "$tag" --repo "$RELEASE_REPO" --pattern "$archive_name" \
            --dir "$cache_dir" 2>/dev/null || say "Appcast: could not fetch $archive_name — continuing"
    done <<< "$tag_list"

    # Which six, chosen by RELEASE ORDER and not by file mtime. `ls -t` was the
    # original rule and it is wrong the moment the cache is filled by downloading:
    # the files land oldest-tag-last, so newest-mtime-first hands back the six
    # *oldest* releases — patches from versions almost nobody is running. GitHub
    # lists releases newest-first, so use that order and stop at six.
    #
    # `cp -n` throughout: never clobber the asset copied in above, whose bytes are
    # the ones being released (its own tag appears in this list on a re-run).
    while IFS= read -r tag; do
        [ -z "$tag" ] && continue
        archive_name="DuoUpdater-${tag#v}-macos.zip"
        [ -f "$cache_dir/$archive_name" ] || continue
        cp -n "$cache_dir/$archive_name" "$appcast_archives_dir/" 2>/dev/null || true
        [ "$(ls "$appcast_archives_dir"/DuoUpdater-*-macos.zip 2>/dev/null | wc -l | tr -d ' ')" -ge 6 ] && break
    done <<< "$tag_list"
    count="$(ls "$appcast_archives_dir"/DuoUpdater-*-macos.zip 2>/dev/null | wc -l | tr -d ' ')"
    say "Appcast: $count archives available for delta generation (cache: $cache_dir)"

    # One archive means one full download for everyone, which is the failure this
    # block exists to prevent and which is invisible in the feed afterwards. It is
    # only legitimate when there is genuinely nothing to patch from — a first publish
    # into an empty feed. Anything else stops here, before a release is created.
    local previous_channel_items
    previous_channel_items="$(python3 - "$REPO_ROOT" "$appcast_clone_dir/appcast.xml" "$RELEASE_CHANNEL" <<'PYCOUNT'
import pathlib, sys
sys.path.insert(0, str(pathlib.Path(sys.argv[1]) / "scripts"))
import appcast_edit
path = pathlib.Path(sys.argv[2])
text = path.read_text() if path.exists() else ""
print(len(appcast_edit.item_versions(appcast_edit.channel_feed(text, sys.argv[3]))))
PYCOUNT
)" || die "could not read previous channel history"
    if [ "$count" -lt 2 ] && [ "$previous_channel_items" -gt 0 ]; then
        if [ "${ALLOW_NO_DELTAS:-0}" = "1" ]; then
            say "ALLOW_NO_DELTAS=1 — publishing with no binary patches; every user downloads the full archive."
        else
            die "only $count archive available, so this release would ship with no binary patches
  while the published feed has entries to patch from. Check \`gh release list\` and the
  cache at $cache_dir, or ALLOW_NO_DELTAS=1 to publish full downloads on purpose."
        fi
    fi
    sparkle_notes="$appcast_archives_dir/$(basename "${ASSET_ZIP%.*}").md"
    cp "$RELEASE_NOTES_FILE" "$sparkle_notes"
    if [ -f "$appcast_clone_dir/appcast.xml" ]; then
        cp "$appcast_clone_dir/appcast.xml" "$appcast_archives_dir/appcast.xml"
        REPO_ROOT="$REPO_ROOT" APPCAST="$appcast_archives_dir/appcast.xml" \
            BUILD="$build" VERSION="$version" RELEASE_CHANNEL="$RELEASE_CHANNEL" \
            python3 - <<'PY' || die "could not prepare the published appcast for regeneration"
import os, pathlib, sys
sys.path.insert(0, os.path.join(os.environ["REPO_ROOT"], "scripts"))
import appcast_edit

path = pathlib.Path(os.environ["APPCAST"])
text = path.read_text()

# `strip_item` runs over the whole document while `generate_appcast` regenerates
# a single channel, so on a multi-channel feed it would delete the other
# channel's entry with nothing to put back. There has never been a second
# channel here; if one appears, stop rather than guess at scoping.
channels = appcast_edit.channel_count(text)
if channels > 1:
    sys.exit(
        f"the published appcast has {channels} channels — this script only handles one.\n"
        "  Scope the item strip to a channel before publishing again.")

text = appcast_edit.channel_feed(text, os.environ["RELEASE_CHANNEL"])
path.write_text(appcast_edit.strip_item(text, os.environ["BUILD"], os.environ["VERSION"]))
PY
    fi

    local channel_flags=()
    [ "$RELEASE_CHANNEL" = "beta" ] && channel_flags=(--channel beta)
    say "Generating Sparkle appcast"
    "$generate_appcast" \
        "${channel_flags[@]+"${channel_flags[@]}"}" \
        --account "$SPARKLE_KEY_ACCOUNT" \
        --download-url-prefix "$DOWNLOAD_PREFIX" \
        --link "$RELEASE_PAGE_URL" \
        --maximum-versions "$APPCAST_MAX_VERSIONS" \
        --embed-release-notes \
        "$appcast_archives_dir" >/dev/null

    # The patches generate_appcast just cut. They live beside the archive and are
    # referenced BY URL from the appcast, so a release that ships the feed without
    # them advertises downloads that 404 — Sparkle then falls back to the full
    # archive, which still installs but saves nothing and costs every client a
    # failed request first. Caught exactly that way on 0.3.62: the feed listed five
    # patches, the release had none of them, and fetching one returned "Not Found".
    delta_assets=()
    while IFS= read -r d; do
        [ -n "$d" ] && delta_assets+=("$d")
    done < <(find "$appcast_archives_dir" -maxdepth 1 -name '*.delta' -type f | sort)
    # Count the PATCHES, not the archives. The gate further up asks how many
    # archives went in, which is the input to this question and not the question:
    # `generate_appcast` skips a delta that is not meaningfully smaller, that it
    # cannot sign, or that failed to build — printing a line and carrying on. Six
    # archives in and zero patches out is exactly as silent as the one-archive
    # case that shipped 0.3.84 with no patches at all.
    if [ ${#delta_assets[@]} -gt 0 ]; then
        say "Appcast: ${#delta_assets[@]} binary patches to upload alongside the archive"
    elif [ "$count" -ge 2 ] && [ "${ALLOW_NO_DELTAS:-0}" != "1" ]; then
        die "$count archives were available but generate_appcast produced no binary
  patches, so every user would download the full archive. Look for its own
  \"skipping delta\" lines above, or ALLOW_NO_DELTAS=1 to publish anyway."
    fi

    # What the regenerated feed has to look like. `$appcast_clone_dir/appcast.xml`
    # is still the published copy and `$appcast_archives_dir/appcast.xml` is the
    # new one, so they can be compared directly.
    #
    # The rule is an exact entry count, not "did anything vanish". Counting
    # losses alone waved through 0.3.49 (one rolls off as one is added, so the
    # count holds), and "at most one lost and it must be the oldest" is trivially
    # true of a one-entry feed that lost its only entry. Knowing the cap makes it
    # exact: the new feed holds everything the old one had plus this version,
    # clipped to the window, and nothing else is acceptable. There is one window
    # per minimum macOS — see `appcast_edit.check_regenerated`.
    local sparkle_bin bundle_id public_key
    sparkle_bin="$(dirname "$generate_appcast")"
    bundle_id="$(unzip -p "$ASSET_ZIP" "$zip_info" | plutil -extract CFBundleIdentifier raw -)"
    public_key="$(unzip -p "$ASSET_ZIP" "$zip_info" | plutil -extract SUPublicEDKey raw -)"
    [ -n "$public_key" ] && [ "$("$sparkle_bin/generate_keys" --account "$SPARKLE_KEY_ACCOUNT" -p)" = "$public_key" ] \
        || die "Sparkle signing account does not match the packaged app"

    BUNDLE_ID="$bundle_id" \
    OLD_APPCAST="$appcast_clone_dir/appcast.xml" NEW_APPCAST="$appcast_archives_dir/appcast.xml" \
        NEW_VERSION="$version" NEW_BUILD="$build" ASSET_ZIP="$ASSET_ZIP" \
        MAX_VERSIONS="$APPCAST_MAX_VERSIONS" REPO_ROOT="$REPO_ROOT" RELEASE_CHANNEL="$RELEASE_CHANNEL" \
        python3 - <<'PY' || die "appcast sanity check failed"
import os, pathlib, sys
sys.path.insert(0, os.path.join(os.environ["REPO_ROOT"], "scripts"))
import appcast_edit

new_path = pathlib.Path(os.environ["NEW_APPCAST"])
new_text = new_path.read_text()
# A first publish into a fresh release repo has no published appcast to compare
# against. Treated as an empty feed rather than crashed on — this used to raise
# FileNotFoundError and report it as "appcast sanity check failed", after the
# release had already been created.
old_path = pathlib.Path(os.environ["OLD_APPCAST"])
all_channels = old_path.read_text() if old_path.exists() else ""
channel = os.environ["RELEASE_CHANNEL"]
old_text = appcast_edit.channel_feed(all_channels, channel)
new_text = appcast_edit.require_channel(new_text, channel)

# `--download-url-prefix` belongs to the release being published, but Sparkle
# applies it to every archive it regenerates. Keep retained items pointed at the
# release where their full archive actually lives; their newly cut patch URLs
# deliberately stay under this release, where the script uploads those patches.
new_text = appcast_edit.restore_archive_urls(old_text, new_text)
# Write only after validation below.

size = pathlib.Path(os.environ["ASSET_ZIP"]).stat().st_size

problems = appcast_edit.check_regenerated(
    old_text, new_text, os.environ["NEW_VERSION"], os.environ["NEW_BUILD"],
    size, int(os.environ["MAX_VERSIONS"]))
old = appcast_edit.short_versions(old_text)
new = appcast_edit.short_versions(new_text)
if problems:
    sys.exit("\n".join(problems)
             + f"\n  before: {', '.join(old) or '(empty)'}"
             + f"\n  after:  {', '.join(new) or '(empty)'}")

merged = appcast_edit.merge_channel(all_channels, new_text, channel)
appcast_edit.check_feed_identity(merged, os.environ["BUNDLE_ID"])
new_path.write_text(merged)

lost = [v for v in old if v not in new]
if lost:
    print(f"  appcast: {', '.join(lost)} rolled off the end of a {os.environ['MAX_VERSIONS']}-entry window")
print(f"  appcast: {len(old)} -> {len(new)} entries, {os.environ['NEW_VERSION']} present, enclosure {size} bytes")
PY

    # URL restoration and channel merging invalidate generate_appcast's signature.
    # Sign the exact bytes push_sparkle_appcast will copy, before publishing assets.
    "$sparkle_bin/sign_update" --account "$SPARKLE_KEY_ACCOUNT" --disable-signing-warning "$appcast_archives_dir/appcast.xml"
    "$sparkle_bin/sign_update" --account "$SPARKLE_KEY_ACCOUNT" --verify "$appcast_archives_dir/appcast.xml"
}

# Commit and push the appcast prepared above. Split from the preparation so
# every check runs before the release exists.
# Whether pull request `$1` actually reached MERGED, waiting up to 30 minutes for
# the required status check to report.
#
# 30 minutes at 30s intervals: `make test` on a hosted runner takes about six, and
# a bound means a wedged check costs a loud failure rather than a release script
# that never returns. An empty number — `gh pr list` raced the create, or changed
# shape — is "unknown", which is treated as not merged.
appcast_pr_merged() {
    local num="$1" state
    [ -n "$num" ] || return 1
    local i
    for i in $(seq 1 60); do
        state="$(gh pr view "$num" --repo "$RELEASE_REPO" --json state -q .state 2>/dev/null || echo "")"
        [ "$state" = "MERGED" ] && return 0
        [ "$state" = "CLOSED" ] && return 1
        sleep 30
    done
    return 1
}

# main's push CI for the appcast merge starts AFTER the feed is live, so it can
# never gate the release — but a red one means main is broken, and until this
# existed nothing said so: on 2026-11-03 the 0.5.18 appcast merge went red
# (`CLIToolProcessOriginTests.readsALiveChild`, a read of a live child that came
# back empty on a loaded runner) and this script still finished green.
#
# It waits for the run rather than sampling it, because "still running" printed
# at the end of the script is the same silence this exists to end. Bounded, so a
# wedged run costs a line rather than a script that never returns:
# POST_MERGE_CI_TIMEOUT=<seconds> moves the bound (0 looks once and leaves),
# SKIP_POST_MERGE_CI=1 skips the check entirely.
report_post_merge_ci() {
    local pr="$1"
    if [ "${SKIP_POST_MERGE_CI:-0}" = "1" ]; then
        say "SKIP_POST_MERGE_CI=1 — not checking main's CI for the merge"
        return 0
    fi
    local sha
    sha="$(gh pr view "$pr" --repo "$RELEASE_REPO" --json mergeCommit \
               -q '.mergeCommit.oid // ""' 2>/dev/null || true)"
    if [ -z "$sha" ]; then
        say "  main CI  : could not read the merge commit — check the Actions page"
        return 0
    fi
    local limit="${POST_MERGE_CI_TIMEOUT:-900}" waited=0
    case "$limit" in ''|*[!0-9]*) limit=900 ;; esac
    say "Waiting for main's CI on the appcast merge (up to $((limit / 60)) min; SKIP_POST_MERGE_CI=1 to skip)"
    local line id status conclusion url
    while :; do
        line="$(gh run list --repo "$RELEASE_REPO" --commit "$sha" --workflow ci.yml --limit 1 \
                    --json databaseId,status,conclusion,url \
                    -q '.[0] | "\(.databaseId) \(.status) \(.conclusion) \(.url)"' 2>/dev/null || true)"
        id=""; status=""; conclusion=""; url=""
        read -r id status conclusion url <<<"$line" || true
        if [ -n "$id" ] && [ "$status" = "completed" ]; then
            if [ "$conclusion" = "success" ]; then
                printf '\033[1;32m   main CI  : green (%s)\033[0m\n' "$url"
            else
                local failed
                failed="$(gh run view "$id" --repo "$RELEASE_REPO" --json jobs \
                    -q '[.jobs[] | select(.conclusion == "failure") | .name] | join(", ")' 2>/dev/null || true)"
                cat <<EOF

$(printf '\033[1;33m! main CI on the appcast merge is %s.\033[0m' "${conclusion:-red}") ${url}
  Failed: ${failed:-unknown}

  The release and the feed are already live, so nothing here is blocked — but
  main is broken and no other step says so. Rerun the failed jobs:

    gh run rerun $id --failed --repo $RELEASE_REPO
EOF
            fi
            return 0
        fi
        # A run that has not appeared within a minute is a gh failure or a
        # missing push trigger, not a slow queue: waiting the whole bound for it
        # would turn this check into the delay it was added to avoid.
        if [ -z "$id" ] && [ "$waited" -ge 60 ]; then
            say "  main CI  : no run found for $sha after ${waited}s — check the Actions page"
            return 0
        fi
        if [ "$waited" -ge "$limit" ]; then break; fi
        if [ "$waited" -gt 0 ] && [ $((waited % 60)) -eq 0 ]; then
            say "  main CI  : ${status:-no run yet} after ${waited}s"
        fi
        sleep 20
        waited=$((waited + 20))
    done
    say "  main CI  : still running after $((limit / 60)) min — ${url:-no run found for $sha}"
    say "  check it when it finishes: red there is a main problem, not a release one."
    return 0
}

push_sparkle_appcast() {
    # The branch the appcast lives on, read from the clone rather than assumed —
    # `gh repo clone` checks out the remote's default branch, whatever it is.
    local appcast_base
    appcast_base="$(git -C "$appcast_clone_dir" rev-parse --abbrev-ref HEAD 2>/dev/null || echo main)"
    cp "$appcast_archives_dir/appcast.xml" "$appcast_clone_dir/appcast.xml"

    local published_at
    published_at="$(gh release view "$TAG" --repo "$RELEASE_REPO" --json publishedAt --jq .publishedAt)"
    [ -n "$published_at" ] || die "missing publication time for $TAG"
    python3 "$REPO_ROOT/scripts/self_changelog.py" "$appcast_notes_root" "$version" \
        --published-at "$published_at" --publish-to "$appcast_clone_dir/changelog/published"

    if [ -n "$(git -C "$appcast_clone_dir" status --short -- appcast.xml changelog/published)" ]; then
        say "Publishing Sparkle appcast to $RELEASE_REPO"
        git -C "$appcast_clone_dir" add appcast.xml changelog/published
        git -C "$appcast_clone_dir" commit -m "Update Sparkle appcast for $TAG" >/dev/null
        # Through a pull request, not a push to the default branch.
        #
        # That branch is protected so nobody can put a rewritten release workflow
        # on it and dispatch it with the Apple signing key. This function and the
        # mini's nightly baseline job were the two things that still needed the
        # direct push; both go through a PR now, so the rule can be turned on.
        #
        # The retry keeps its original reason: the clone is taken before the
        # release is created and the asset uploaded, so minutes pass before this
        # runs and another commit can land in between. What used to be a rebase
        # before re-pushing is now a rebase before opening a fresh PR — the
        # failure it handles (somebody else moved the branch) is the same one.
        local attempt branch
        for attempt in 1 2 3; do
            branch="appcast/${TAG}-$(date -u +%Y%m%dT%H%M%SZ)-$attempt"
            if git -C "$appcast_clone_dir" push origin "HEAD:refs/heads/$branch" >/dev/null 2>&1 \
                && gh pr create --repo "$RELEASE_REPO" --base "$appcast_base" --head "$branch" \
                       --title "Update Sparkle appcast for $TAG" \
                       --body "Published by scripts/publish-release.sh for $TAG." >/dev/null 2>&1
            then
                # Read before a merge deletes the branch this looks up by.
                local pr_num
                pr_num="$(gh pr list --repo "$RELEASE_REPO" --head "$branch" \
                              --json number -q '.[0].number' 2>/dev/null || echo "")"
                # `--auto` is what works once a required check exists; a PR with
                # nothing pending is mergeable immediately and `--auto` refuses
                # it, which is not a failure. Both forms delete the branch.
                if gh pr merge "$branch" --repo "$RELEASE_REPO" --squash --delete-branch --auto >/dev/null 2>&1 \
                    || gh pr merge "$branch" --repo "$RELEASE_REPO" --squash --delete-branch >/dev/null 2>&1; then
                    # ENABLING auto-merge is not merging. `--auto` returns success
                    # the moment GitHub accepts the request, minutes before the
                    # required check reports, so returning here would let the
                    # release finish and report success over a feed that had not
                    # been updated — and if the check then went red, nothing would
                    # ever say so. The whole point of the die below is that this
                    # failure is loud; it cannot be loud from a promise.
                    if appcast_pr_merged "$pr_num"; then
                        # Read at the end of the script: the merge starts a push
                        # run that this function is too early to judge.
                        MERGED_APPCAST_PR="$pr_num"
                        return 0
                    fi
                    # A pending or rejected check is not repaired by opening a
                    # second pull request for the same commit, so stop retrying
                    # and let the operator see it. The retry below exists for a
                    # different failure — somebody else moved the branch.
                    break
                fi
                say "  appcast PR opened but did not merge (attempt $attempt)"
            else
                say "  appcast branch/PR failed (attempt $attempt) — rebasing onto the current head"
            fi
            git -C "$appcast_clone_dir" fetch origin --quiet 2>/dev/null || true
            git -C "$appcast_clone_dir" pull --rebase --quiet origin "$appcast_base" 2>/dev/null || true
        done
        die "the GitHub Release for $TAG IS LIVE, but the Sparkle appcast could NOT be
  merged. Users will not be offered it until the feed is updated. Look for an open
  \"Update Sparkle appcast for $TAG\" pull request — it may simply still be waiting
  on the required \`test\` check, in which case it merges itself and nothing more is
  needed; if that check went red, fix it and merge. Re-running this script also
  works — the release is updated in place and the appcast retried."
    else
        say "Sparkle appcast already up to date"
    fi
}

# Refuse to publish a build the updater cannot see as new.
#
# Sparkle decides "is this newer" from CFBundleVersion (sparkle:version), not
# from the version name. 0.3.51 shipped with CURRENT_PROJECT_VERSION left at the
# previous release's value, so every user already on 0.3.50 was told they were
# up to date and never offered it; 0.3.52 exists only to correct that. Nothing
# in this script noticed. It does now, before anything is built.
#
# Read the live appcast from git rather than the raw.githubusercontent URL: that
# CDN lags several minutes and no cache-buster gets through it, so it is exactly
# blind to the failure "the last push did not land".
preflight_build_is_newer() {
    local published
    if [ "${SKIP_BUILD_CHECK:-0}" = "1" ]; then
        say "SKIP_BUILD_CHECK=1 — NOT checking that this build is newer than the published one."
        say "  Users already on the published build will not be offered this release."
        return 0
    fi
    # Every failure below is fatal, and that is the whole point. "I could not read
    # the published appcast" and "there is no published appcast" are different
    # facts, and the old code reported both as the second and carried on. The
    # appcast is pushed from a throwaway clone, so this checkout's `origin/main`
    # only learns the last release through this fetch: swallow a failed fetch and
    # the baseline silently rewinds to the release before last, which is enough to
    # wave through the exact omission this check exists for. SKIP_BUILD_CHECK=1 is
    # the way past it — loudly, and on purpose.
    git -C "$REPO_ROOT" fetch origin main --quiet \
        || die "could not fetch origin/main, so the published build number is unknown.
  Publishing on a stale baseline is how 0.3.51 shipped unreachable. Fix the
  network, or SKIP_BUILD_CHECK=1 if you have checked the feed by hand."
    git -C "$REPO_ROOT" rev-parse --verify --quiet origin/main >/dev/null \
        || die "no origin/main in this checkout, so the published appcast cannot be read.
  SKIP_BUILD_CHECK=1 to publish anyway."
    if ! published="$(git -C "$REPO_ROOT" show origin/main:appcast.xml 2>/dev/null)"; then
        # The ref resolves but carries no appcast: a genuine first publish.
        say "No appcast on origin/main yet — first publish, nothing to compare"
        return 0
    fi

    APPCAST_XML="$published" NEW_BUILD="$build" python3 - <<'PY' || die "build number check failed"
import os, re, sys
xml = os.environ["APPCAST_XML"]
new = os.environ["NEW_BUILD"]
builds = [int(b) for b in re.findall(r"<sparkle:version>\s*(\d+)\s*</sparkle:version>", xml)]
if not builds:
    # An empty feed is the documented starting state and is fine. A feed with
    # items but no readable build number is not: Sparkle also permits
    # `sparkle:version` as an enclosure attribute, and a format change that this
    # pattern cannot read must not be reported as "nothing to compare".
    if "<item" in xml:
        sys.exit(
            "the published appcast has items but no <sparkle:version> element.\n"
            "  The format changed and this check can no longer read it — fix the\n"
            "  pattern rather than publishing blind (SKIP_BUILD_CHECK=1 to override).")
    print("  the published appcast is empty — nothing to compare")
    sys.exit(0)
try:
    mine = int(new)
except ValueError:
    sys.exit(f"CURRENT_PROJECT_VERSION {new!r} is not a number; Sparkle compares it numerically")
top = max(builds)
# Re-running a publish for a version that is already the newest entry is a
# supported operation — `gh release edit`/`upload --clobber` on this side, and
# `strip_item` plus an unchanged feed on the other. Only the exact same build
# qualifies: anything lower really is unreachable for users on `top`.
if mine == top and os.environ.get("REISSUE") == "1":
    print(f"  REISSUE=1 — republishing build {mine}, already the newest published entry")
    sys.exit(0)
if mine <= top:
    sys.exit(
        f"CURRENT_PROJECT_VERSION is {mine}, but the published appcast already has {top}.\n"
        f"  Sparkle compares CFBundleVersion, so every user on build {top} would be told\n"
        f"  they are up to date and never offered this release. Bump\n"
        f"  CURRENT_PROJECT_VERSION in App/project.yml (both occurrences).\n"
        f"  If you meant to re-publish build {top} rather than ship a new one, REISSUE=1."
    )
print(f"  build {mine} > published {top}")
PY
}

# The commit the artifact is built from, and the one the tag will point at.
# Nothing else in this script tied the two together: the zip comes from the
# working tree, the tag came from whatever the remote default branch happened to
# be. A dirty tree means the zip contains code that is in no commit at all, so
# the tag cannot be honest about it either way.
RELEASE_COMMIT="$(git -C "$REPO_ROOT" rev-parse HEAD)"
if [ -n "$(git -C "$REPO_ROOT" status --porcelain)" ]; then
    if [ "${ALLOW_DIRTY_TREE:-0}" = "1" ]; then
        say "ALLOW_DIRTY_TREE=1 — publishing from a dirty tree; the tag will NOT match the artifact."
    else
        die "the working tree has uncommitted changes, so tag $TAG would not describe
  what is in the artifact. Commit them, or ALLOW_DIRTY_TREE=1 to publish anyway."
    fi
fi

# Whether the tag may be pinned to this commit at all.
#
# Only when the release is going to the repository this commit lives in. The
# documented RELEASE_REPO override points somewhere else, where a SHA from here
# means nothing — GitHub answers 422 invalid target_commitish — so pinning would
# quietly kill an escape hatch the header advertises. There, fall back to gh's
# default (the remote's own default branch), which is what it always did.
RELEASE_TARGET_FLAG=""
origin_slug="$(git -C "$REPO_ROOT" remote get-url origin 2>/dev/null \
    | sed -E 's#^git@github\.com:#https://github.com/#; s#\.git$##; s#^https://github\.com/##' || true)"
if [ "$origin_slug" = "$RELEASE_REPO" ]; then
    RELEASE_TARGET_FLAG=1
else
    say "RELEASE_REPO ($RELEASE_REPO) is not this checkout's origin ($origin_slug)"
    say "  — the tag will be created from that repo's default branch, not $RELEASE_COMMIT"
fi

# HEAD being committed is not the same as GitHub having it. An unpushed HEAD
# answers 422 invalid target_commitish — cleanly, but only after build, notarize
# and appcast preparation have run, i.e. tens of minutes in, as a raw API blob.
if [ -n "$RELEASE_TARGET_FLAG" ]; then
    git -C "$REPO_ROOT" fetch origin --quiet 2>/dev/null || true
    if [ -z "$(git -C "$REPO_ROOT" branch -r --contains "$RELEASE_COMMIT" 2>/dev/null)" ]; then
        if [ "${ALLOW_UNPUSHED:-0}" = "1" ]; then
            say "ALLOW_UNPUSHED=1 — $RELEASE_COMMIT is on no remote branch;"
            say "  the tag will be created from the default branch, which does NOT contain this build."
            RELEASE_TARGET_FLAG=""
        else
            die "$RELEASE_COMMIT is on no remote branch, so GitHub cannot tag it.
  Push the branch first, or ALLOW_UNPUSHED=1 to let gh tag the default branch instead."
        fi
    fi
fi

say "Checking the build number against the published appcast"
preflight_build_is_newer

# The tests are the only gate this project has — there is no CI on pull
# requests — and until now `make release` did not run them, so a release could
# go out over a red suite without anyone being asked.
# Not under SKIP_TESTS: these cover the appcast surgery this script is about to
# perform, they need no network, and they finish in milliseconds.
say "Checking the appcast editing rules"
python3 "$REPO_ROOT/scripts/test_appcast_edit.py" \
    || die "the appcast edit tests failed — refusing to publish."

if [ "${SKIP_TESTS:-0}" = "1" ]; then
    say "SKIP_TESTS=1 — NOT running the test suite before publishing."
else
    say "Running tests before publishing (SKIP_TESTS=1 to override)"
    # Not the only gate any more — .github/workflows/ci.yml runs the same
    # `make test`, split into parallel jobs, on every pull request — but still
    # the only one that runs against
    # the exact tree being published.
    # `make test`, not one package: this ran only DuoUpdaterCore, so a red CLI
    # suite published. Output is NOT swallowed — some of these tests hit the
    # network, and swallowing makes "the network blipped" and "the suite is red"
    # the same silence.
    ( cd "$REPO_ROOT" && make test ) || die "tests failed — refusing to publish."
fi

if [ -n "${CI_RUN_ID:-}" ]; then
    # Take the artifact built by .github/workflows/release-build.yml instead of
    # building here. The point is not convenience: a locally built binary is one
    # that nobody outside this Mac can tie to the published source, while this one
    # carries SLSA build provenance that anyone can check with
    # `gh attestation verify`. The publishing half stays local because the Sparkle
    # EdDSA key does — see that workflow's header for why the two keys differ.
    #
    # Everything below runs BEFORE the artifact is used for anything, because this
    # is the one path where the bytes were produced somewhere we do not control.
    say "CI_RUN_ID=$CI_RUN_ID — using that run's artifact instead of building"
    ci_dir="$(mktemp -d "${TMPDIR:-/tmp}/duo-ci-artifact.XXXXXX")"
    gh run download "$CI_RUN_ID" --repo "$RELEASE_REPO" \
        --name DuoUpdater-notarized --dir "$ci_dir" \
        || die "could not download the artifact from run $CI_RUN_ID"
    ci_zip="$ci_dir/DuoUpdater-notarized.zip"
    [ -f "$ci_zip" ] || die "run $CI_RUN_ID had no DuoUpdater-notarized.zip"

    # Provenance first. `--signer-workflow` is the part that carries the weight:
    # without it any attestation from any workflow in this repository would pass,
    # which is most of the guarantee gone. `--deny-self-hosted-runners` matters
    # here specifically — a self-hosted runner running as the desktop user is why
    # this repository deleted its previous workflow when it went public.
    say "Verifying the artifact's build provenance"
    # `--source-digest` is the one that ties the binary to THIS release.
    # `--signer-workflow` constrains the workflow path and nothing else: it does
    # not look at the ref or the commit, so without this line an artifact built
    # from any branch, at any commit, passes. That is not hypothetical — the first
    # end-to-end run of this path verified an artifact built from
    # `refs/heads/claude/ci-release-provenance` at a commit that was not the
    # release commit, and every gate was green.
    #
    # The version check further down does NOT cover this. It compares
    # CFBundleShortVersionString and CFBundleVersion, so every commit between two
    # version bumps is identical to it: it catches a stale version, never a
    # different commit.
    gh attestation verify "$ci_zip" --repo "$RELEASE_REPO" \
        --signer-workflow "$RELEASE_REPO/.github/workflows/release-build.yml" \
        --source-digest "$RELEASE_COMMIT" \
        --deny-self-hosted-runners \
        || die "the artifact from run $CI_RUN_ID has no valid provenance for commit
  $RELEASE_COMMIT from $RELEASE_REPO/.github/workflows/release-build.yml.
  Run that workflow on the commit you are releasing, and use ITS run id."

    # `notarize.sh` did not run here, so its gates have not run either. They are
    # not optional just because a green workflow produced the file: this script is
    # the last place that can refuse, and an unsigned, unstapled or wrongly-teamed
    # build reaches users as "damaged" with no way back.
    say "Checking the artifact is signed, hardened and stapled"
    ci_team="${DUO_TEAM_ID:-RS59HDH7Y3}"
    ci_unpack="$ci_dir/unpacked"
    mkdir -p "$ci_unpack"
    ditto -x -k "$ci_zip" "$ci_unpack" || die "could not unpack $ci_zip"
    # No `| head`: under `pipefail` a closed pipe turns a benign multi-match into a
    # silent non-zero exit. Count first, then take one, so "more than one .app"
    # gets a sentence instead of an unexplained death.
    ci_apps="$(find "$ci_unpack" -maxdepth 1 -name '*.app' -type d)"
    ci_app_count="$(printf '%s\n' "$ci_apps" | grep -c . || true)"
    [ "$ci_app_count" -eq 1 ] || die "expected exactly one .app in the artifact from
  run $CI_RUN_ID, found $ci_app_count."
    ci_app="$ci_apps"
    # `|| true`: `codesign -dvv` exits non-zero for a COMPLETELY unsigned bundle,
    # and under `set -e` that kills the script here with no message at all — before
    # the four gates below can say which one failed.
    ci_sig="$(codesign -dvv "$ci_app" 2>&1 || true)"
    case "$ci_sig" in *"adhoc"*) die "the CI artifact is AD-HOC signed";; esac
    case "$ci_sig" in
        *"TeamIdentifier=$ci_team"*) ;;
        *) die "the CI artifact is not signed by team $ci_team";;
    esac
    case "$ci_sig" in
        *"flags=0x10000(runtime)"*) ;;
        *) die "the CI artifact does not have the hardened runtime enabled";;
    esac
    # The fourth gate, and the one this path was missing while its own comment
    # claimed to re-apply "notarize.sh's own gates": a build carrying
    # get-task-allow is debuggable, which is exactly what must not ship.
    ci_ents="$(codesign -d --entitlements :- "$ci_app" 2>&1 || true)"
    case "$ci_ents" in
        *"com.apple.security.get-task-allow"*)
            die "the CI artifact carries the get-task-allow entitlement";;
    esac
    # And notarize.sh's last gate: none of a developer build's hooks.
    "$REPO_ROOT/scripts/check-no-dev-hooks.sh" "$ci_app" \
        || die "the CI artifact carries developer hooks"
    xcrun stapler validate "$ci_app" >/dev/null 2>&1 \
        || die "the CI artifact is not stapled — Gatekeeper would need the network to admit it"
    spctl -a -t exec "$ci_app" >/dev/null 2>&1 \
        || die "Gatekeeper rejects the CI artifact"
    printf '   %s\n' "$(printf '%s\n' "$ci_sig" | sed -n 's/^Authority=/Authority=/p' | head -n 1)"

    # Uploaded by the same run as its own artifact. A run from before the dSYM
    # was kept has none, and is refused below by check_dsym_matches.
    gh run download "$CI_RUN_ID" --repo "$RELEASE_REPO" \
        --name DuoUpdater-dSYM --dir "$ci_dir/dsym" \
        || die "could not download the dSYM artifact from run $CI_RUN_ID"

    mkdir -p "$DIST_DIR"
    cp "$ci_zip" "$FINAL_ZIP"
    cp "$ci_dir/dsym/DuoUpdater-dSYM.zip" "$DSYM_ZIP"
    rm -rf "$ci_dir"
elif [ "$SKIP_NOTARIZE" = "1" ]; then
    say "SKIP_NOTARIZE=1 — NOT rebuilding; reusing $FINAL_ZIP as it stands."
    say "  (its version is checked below, but nothing else about it is.)"
else
    say "Building and notarizing release artifact"
    "$REPO_ROOT/scripts/notarize.sh"
fi

[ -f "$FINAL_ZIP" ] || die "notarized zip not found: $FINAL_ZIP"
mkdir -p "$DIST_DIR"

# The zip must contain the versions we are about to tag. With SKIP_NOTARIZE=1
# this script reuses whatever `dist/DuoUpdater-notarized.zip` is lying around,
# which can be the previous build — a silent path to "the tag says A, the
# binary is B".
# Checked before it is copied to this version's name. Copying first left a
# rejected stale zip sitting in dist/ renamed to the version it is NOT — a trap
# for the next SKIP_NOTARIZE=1 run, which reuses whatever is lying around.
say "Checking the artifact's own version"
zip_info="$(unzip -Z1 "$FINAL_ZIP" | grep -m1 -E '^[^/]+\.app/Contents/Info\.plist$' || true)"
[ -n "$zip_info" ] || die "no app Info.plist inside $FINAL_ZIP"
zip_short="$(unzip -p "$FINAL_ZIP" "$zip_info" | plutil -extract CFBundleShortVersionString raw - 2>/dev/null || true)"
zip_build="$(unzip -p "$FINAL_ZIP" "$zip_info" | plutil -extract CFBundleVersion raw - 2>/dev/null || true)"
[ "$zip_short" = "$version" ] \
    || die "artifact is version $zip_short but this release is $version — stale zip? (rebuild, or unset SKIP_NOTARIZE)"
[ "$zip_build" = "$build" ] \
    || die "artifact is build $zip_build but this release is build $build — stale zip? (rebuild, or unset SKIP_NOTARIZE)"

zip_channel="$(unzip -p "$FINAL_ZIP" "$zip_info" | plutil -extract DuoReleaseChannel raw - 2>/dev/null || true)"
[ "$zip_channel" = "$RELEASE_CHANNEL" ] || die "artifact channel $zip_channel does not match $RELEASE_CHANNEL — rebuild the correct channel"

say "Checking the dSYM belongs to this build"
check_dsym_matches "$FINAL_ZIP" "$DSYM_ZIP"

cp "$FINAL_ZIP" "$ASSET_ZIP"
cp "$DSYM_ZIP" "$DSYM_ASSET"
checksum="$(shasum -a 256 "$ASSET_ZIP" | awk '{print $1}')"

if [ -z "$RELEASE_NOTES_FILE" ]; then
    RELEASE_NOTES_FILE="$AUTO_NOTES"
    python3 "$REPO_ROOT/scripts/self_changelog.py" "$REPO_ROOT" "$version" --notes-file "$RELEASE_NOTES_FILE"
else
    python3 "$REPO_ROOT/scripts/self_changelog.py" "$REPO_ROOT" "$version" --check-file "$RELEASE_NOTES_FILE"
fi

[ -f "$RELEASE_NOTES_FILE" ] || die "release notes file not found: $RELEASE_NOTES_FILE"

# The GitHub release page is where someone downloads DuoUpdater for the FIRST
# time, so it's the one place that has to state what it runs on: an Intel Mac
# would otherwise download, unzip, and get "cannot be opened" with no
# explanation. Appended into a separate file rather than onto $RELEASE_NOTES_FILE
# — that same file becomes the Sparkle release notes shown inside the app, where
# a requirements line is pure noise (anyone reading it is already running us on
# a supported Mac). Keeping the two bodies distinct also means a hand-supplied
# --notes-file is never modified on disk.
GITHUB_NOTES_FILE="$DIST_DIR/release-notes-$TAG-github.md"
{
    cat "$RELEASE_NOTES_FILE"
    cat <<'EOF'

---

**Requires macOS 15 or later on an Apple Silicon Mac.** Intel Macs are not supported.
EOF
} > "$GITHUB_NOTES_FILE"

release_exists=0
if gh release view "$TAG" --repo "$RELEASE_REPO" >/dev/null 2>&1; then
    release_exists=1
fi

# A draft is not downloadable; a prerelease only enters the explicit beta channel.
# The shared appcast is read by every client, but Sparkle filters tagged items.
# Historically prereleases never entered it at all:
# every installed copy reads it. Pushing a feed entry for a draft points Sparkle
# at a download URL that 404s for anyone who is not the author, on every check.
# Whether the release will be visible to users, read from GITHUB rather than
# from this run's env vars — those describe what THIS invocation asked for, and
# the release may already be something else.
#
# Two ways that bites. `gh release edit` is never given --draft=false, so a
# release created with DRAFT_RELEASE=1 stays a draft when a later run "publishes"
# it — and that later run, with the flag unset, would push a feed pointing at a
# draft's download URL, which 404s for everyone but the author. And `gh release
# create` with an asset creates a draft, uploads, then publishes, so an
# interrupted upload leaves a draft behind that the next run adopts.
is_draft=0
is_prerelease=0
if [ "$release_exists" = "1" ]; then
    is_draft="$(gh release view "$TAG" --repo "$RELEASE_REPO" --json isDraft \
        --jq 'if .isDraft then 1 else 0 end' 2>/dev/null || echo 1)"
    is_prerelease="$(gh release view "$TAG" --repo "$RELEASE_REPO" --json isPrerelease \
        --jq 'if .isPrerelease then 1 else 0 end' 2>/dev/null || echo 1)"
fi
[ "$DRAFT_RELEASE" = "1" ] && is_draft=1
[ "$PRERELEASE" = "1" ] && is_prerelease=1

publishes_appcast=1
if [ "$is_draft" = "1" ] || { [ "$is_prerelease" = "1" ] && [ "$RELEASE_CHANNEL" != "beta" ]; }; then
    publishes_appcast=0
fi

# Build and check the feed BEFORE the release exists, so a refusal here does not
# leave a published release with nothing pointing at it.
if [ "$publishes_appcast" = "1" ]; then
    prepare_sparkle_appcast
else
    say "Draft/prerelease — the Sparkle appcast will NOT be updated"
    say "  (a draft's download URL is not reachable by users; the feed stays as it is)"
fi

# GitHub refuses --latest on a draft or a prerelease ("Drafts and prereleases
# cannot be set as latest"), and LATEST_RELEASE defaults to 1, so passing it
# unconditionally meant relying on that refusal being silent.
release_flags=()
[ "$is_draft" = "1" ] && release_flags+=(--draft)
[ "$is_prerelease" = "1" ] && release_flags+=(--prerelease)
if [ "$LATEST_RELEASE" = "1" ] && [ "$is_draft" = "0" ] && [ "$is_prerelease" = "0" ]; then
    release_flags+=(--latest)
fi

if [ "$release_exists" = "1" ]; then
    say "Updating existing release $TAG in $RELEASE_REPO"
    # The state flags go on this path too. Without them `gh release edit` leaves
    # draft/prerelease exactly as it found them, so nothing could ever promote a
    # draft to a real release, and the appcast decision above would disagree with
    # what GitHub actually serves.
    gh release edit "$TAG" \
        --repo "$RELEASE_REPO" \
        --title "$TITLE" \
        --notes-file "$GITHUB_NOTES_FILE" \
        --draft="$([ "$is_draft" = "1" ] && echo true || echo false)" \
        --prerelease="$([ "$is_prerelease" = "1" ] && echo true || echo false)"
    gh release upload "$TAG" "$ASSET_ZIP" "$DSYM_ASSET" "${delta_assets[@]+"${delta_assets[@]}"}" \
        --repo "$RELEASE_REPO" \
        --clobber
else
    say "Creating release $TAG in $RELEASE_REPO"
    # `"${a[@]}"` on an empty array is an unbound-variable error under bash 3.2
    # (what /usr/bin/env bash is on macOS) with `set -u`, so the guarded form has
    # to be at the USE site — reassigning the array beforehand does nothing.
    gh release create "$TAG" "$ASSET_ZIP" "$DSYM_ASSET" "${delta_assets[@]+"${delta_assets[@]}"}" \
        --repo "$RELEASE_REPO" \
        ${RELEASE_TARGET_FLAG:+--target "$RELEASE_COMMIT"} \
        --title "$TITLE" \
        --notes-file "$GITHUB_NOTES_FILE" \
        "${release_flags[@]+"${release_flags[@]}"}"

    # `--target` is documented as "Unused if the Git tag already exists", and
    # `gh release delete` leaves the tag behind unless asked to remove it. So the
    # delete-fix-republish loop can silently attach a new artifact to the old
    # tag's commit — the exact "tag says A, binary is B" this flag was added to
    # prevent. Verify rather than trust.
    if [ -n "${RELEASE_TARGET_FLAG:-}" ]; then
        tagged="$(gh api "repos/$RELEASE_REPO/git/ref/tags/$TAG" --jq '.object.sha' 2>/dev/null || true)"
        if [ -n "$tagged" ] && [ "$tagged" != "$RELEASE_COMMIT" ]; then
            die "tag $TAG points at $tagged, but this artifact was built from $RELEASE_COMMIT.
  The tag already existed, so --target was ignored. Delete it with
  'gh release delete $TAG --cleanup-tag --repo $RELEASE_REPO' and re-run."
        fi
    fi
fi

if [ "$publishes_appcast" = "1" ]; then
    push_sparkle_appcast
fi

cat <<EOF

$(printf '\033[1;32m✓ Published successfully.\033[0m')
   repo     : $RELEASE_REPO
   tag      : $TAG
   title    : $TITLE
   asset    : $ASSET_ZIP
   dSYM     : $DSYM_ASSET
   appcast  : https://raw.githubusercontent.com/$RELEASE_REPO/main/appcast.xml
   notes    : $RELEASE_NOTES_FILE (in-app) / $GITHUB_NOTES_FILE (release page)
   sha256   : $checksum
EOF

# The Homebrew cask (jizhi0v0/homebrew-tap, `brew install --cask
# jizhi0v0/tap/duoupdater`) pins a version and a sha256, so each release bumps it.
# Warn-only: the cask is `auto_updates`, so a tap one release behind installs a
# build that Sparkle updates within the hour. Failing the script here, after the
# release is live, would only hide the steps printed below.
# Gated on feed publication AND stable status: a draft's assets 404 for
# everyone but the author, so every `brew install` would fail, and a prerelease
# would hand brew users a build the stable feed never offered. The cask follows
# the appcast, never ahead of it.
# DUO_SKIP_HOMEBREW_TAP=1 skips it, for a release published from a fork.
# A function so scripts/test_publish_release.py can run it against a stub.
bump_homebrew_tap() {
    if [ "$publishes_appcast" != "1" ] || [ "${is_prerelease:-0}" = "1" ]; then
        printf '   tap      : not bumped — a draft or prerelease stays off the Homebrew cask\n'
        return 0
    fi
    [ "${DUO_SKIP_HOMEBREW_TAP:-}" = "1" ] && return 0
    if ! python3 "$REPO_ROOT/scripts/homebrew_tap.py" "$version" "$checksum"; then
        cat <<EOF

$(printf '\033[1;33m! The Homebrew tap was not bumped.\033[0m') New brew installs get the previous
  version until it is; Sparkle then updates them. To retry by hand:

    python3 "$REPO_ROOT/scripts/homebrew_tap.py" $version $checksum
EOF
    fi
    return 0
}
bump_homebrew_tap

# The published What's New documents substitute changelog/<lang>.md over
# the English history version by version (see self_changelog.py). A version those files don't cover falls
# back to English — deliberately, so a translation being behind can never truncate
# the history or hold up a release. The cost of that choice is that nothing fails
# when a release ships untranslated: the guard test in DuoUpdaterCore only requires
# the languages to move TOGETHER over a hole-free run, never that they have caught
# up to the newest version — requiring that would turn it red on every release day,
# and a test that is red on release day is a test people disable.
#
# So this print is the only thing standing between "translations lag by a release"
# and "translations stopped a year ago". It lives here rather than in the test
# suite for the same reason the site-sync note below does: a reminder is worth
# something only at the moment it is actionable, and that moment is now — the
# version exists and its English notes are written and published.
#
# Mind the apostrophes below: bash 3.2 (what macOS ships) still balances quotes
# while scanning for the closing paren of a command substitution, even inside a
# quoted heredoc it will not otherwise expand. A lone `'` in a Python comment in
# here is a parse error in this whole file, reported at a line hundreds down.
untranslated="$(
    ROOT="$REPO_ROOT" VERSION="$version" python3 - <<'I18N_PY'
import os, pathlib, re
root = pathlib.Path(os.environ["ROOT"])
version = os.environ["VERSION"]
# Derived from what is on disk, never from a list written here — a hand-kept list
# stops being true the day a language is added. The other half of the question,
# "does a shipped language have a file at all", belongs to the guard test.
pat = re.compile(r'^##[ \t]+' + re.escape(version) + r'[ \t]*$', re.MULTILINE)
missing = []
for f in sorted((root / "changelog").glob("*.md")):
    try:
        if not pat.search(f.read_text(encoding="utf-8")):
            missing.append(f.stem)
    except OSError:
        missing.append(f.stem)
print(" ".join(missing))
I18N_PY
)"
if [ -n "$untranslated" ]; then
    cat <<EOF

$(printf '\033[1;33m! %s has no translated release notes yet.\033[0m' "$version") Missing: $untranslated

  Readers in those languages get this one version in English; everything below it
  stays translated, so it reads as one English entry at the top rather than as
  breakage. Nothing is broken — it just is not done.

  To finish it, add a "## $version" section to each of:
$(for l in $untranslated; do printf '    changelog/%s.md\n' "$l"; done)

  Match the English categories and bullets, then regenerate all published editions:
    python3 scripts/self_changelog.py . "$version" --refresh
  Include the generated histories with the translations in the same PR.
EOF
elif [ -d "$REPO_ROOT/changelog" ]; then
    printf '\033[1;32m   i18n     : all translations already cover %s\033[0m\n' "$version"
fi

# duoupdater.app is a separate repo that keeps a COMMITTED COPY of CHANGELOG.md,
# refreshed by its own `npm run sync` — nothing about publishing here touches it.
# So the site silently stops at whatever version was last synced, and "remember to
# sync" has now failed twice: 0.3.50–0.3.53 went unpublished for days, the rule was
# written down on 2026-08-22, and 0.3.56 — the very next release — was missed the
# same way. A note nobody reads at the right moment is not a fix; this prints at
# the one moment it is actionable, and says what the site actually has rather than
# reminding in the abstract.
#
# The trap underneath it: the site's own guard drops changelog sections newer than
# the newest LOCAL git tag, and `gh release create` makes the tag on GitHub. Without
# a fetch first, that guard holds back the release that was just published, prints
# one `held back` line, and exits 0 — so `npm run sync` looks like it worked.
#
# ⚠️ Resolved from the MAIN working tree, not from `$REPO_ROOT`. `$REPO_ROOT` is
# whatever checkout is publishing, and releasing from a worktree makes the default
# `.claude/worktrees/<name>/../duo-updater-site` — a path that does not exist, so
# the whole block below is skipped and prints NOTHING. That is what happened on
# 0.3.84: neither branch ran, and the safeguard written because this step had been
# forgotten twice was itself silently absent. `git worktree list` names the main
# tree first, which is the one with a sibling site checkout.
# `|| true` for the same reason the line below it has one: this is a pipeline
# assignment under `set -e`, so a failing `git worktree list` would end the script
# silently, right after a successful publish — the shape this block exists to fix.
main_tree="$(git -C "$REPO_ROOT" worktree list --porcelain 2>/dev/null \
    | awk '/^worktree /{print $2; exit}' || true)"
site_repo="${DUO_SITE_REPO:-${main_tree:-$REPO_ROOT}/../duo-updater-site}"
if [ -d "$site_repo/.git" ]; then
    synced="$(git -C "$site_repo" log -1 --pretty=%s 2>/dev/null || true)"
    case "$synced" in
        *"through $version"*)
            printf '\033[1;32m   site     : duoupdater.app already synced through %s\033[0m\n' "$version"
            ;;
        *)
            cat <<EOF

$(printf '\033[1;33m! duoupdater.app is NOT synced yet.\033[0m') Its last sync commit reads:
     ${synced:-<no commits>}

  Run these, in this order — the fetch is load-bearing, not hygiene:

    git -C "$REPO_ROOT" fetch --tags
    cd "$site_repo" && npm run sync

  Then check the sync printed "through $version" and did NOT print "held back",
  and finish with: npm run build && git commit -am "Sync content through $version" && git push
EOF
            ;;
    esac

    # The site also says which macOS it needs, in hand-written copy, and the sync
    # above does not touch that. Raising the deployment target changes the answer
    # the moment this release is out. Compared against the app just shipped, not
    # App/project.yml. Warn-only, like the sync note; see the script.
    release_min="$(unzip -p "$ASSET_ZIP" "$zip_info" \
        | plutil -extract LSMinimumSystemVersion raw - 2>/dev/null || true)"
    python3 "$REPO_ROOT/scripts/site_floor.py" "$site_repo" "$release_min" || true
else
    # Saying nothing is what this check did on 0.3.84, and "no output" reads exactly
    # like "nothing to do". If the site checkout cannot be found, say so.
    cat <<EOF

$(printf '\033[1;33m! Could not check duoupdater.app.\033[0m') No git checkout at:
     $site_repo

  The site keeps a committed copy of CHANGELOG.md and will stay on the previous
  version until someone syncs it. Point DUO_SITE_REPO at the checkout, or sync by
  hand — see the steps in this script beside this message.
EOF
fi

# Last, and only after a feed update actually merged: the push run it starts is
# the one CI on this release that nothing else looks at (see the function).
if [ -n "${MERGED_APPCAST_PR:-}" ]; then
    report_post_merge_ci "$MERGED_APPCAST_PR"
fi
