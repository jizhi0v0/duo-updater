#!/usr/bin/env bash
#
# Refuse to deploy a build whose languages did not compile in.
#
# An incremental xcodebuild after an edit to Localizable.xcstrings can empty the
# compiled .lproj folders and not refill them. The app then ships with every
# language directory present and every one of them empty, so every string falls
# back to its English source — while the build reports success, codesign is
# happy, and the version gates are happy. Nothing anywhere says a word. Deleting
# the derived-data directory fixes it in a minute; the cost of not noticing is a
# release that is English for everyone.
#
# The language list comes from the catalog rather than from a list written here,
# so adding a language cannot leave this check testing six of seven.
#
# Usage:  scripts/verify-localizations.sh <path-to-app> [path-to-xcstrings]
#
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="${1:?usage: verify-localizations.sh <path-to-app> [catalog]}"
CATALOG="${2:-$REPO/App/Resources/Localizable.xcstrings}"

die() { printf '\033[1;31m✗ %s\033[0m\n' "$*" >&2; exit 1; }

[ -d "$APP" ]     || die "no app at $APP"
[ -f "$CATALOG" ] || die "no string catalog at $CATALOG"

langs="$(CATALOG="$CATALOG" python3 -c '
import json, os
catalog = json.load(open(os.environ["CATALOG"], encoding="utf-8"))
langs = {lang for entry in catalog["strings"].values()
              for lang in entry.get("localizations", {})}
langs.add(catalog.get("sourceLanguage", "en"))
print(" ".join(sorted(langs)))
')"
[ -n "$langs" ] || die "could not read the language list out of $CATALOG"

missing=""
for lang in $langs; do
    [ -s "$APP/Contents/Resources/$lang.lproj/Localizable.strings" ] || missing="$missing $lang"
done

# A feature table may have no explicit source-language file, or compile
# plurals to .stringsdict. Ask the compiler which files this build needs.
if [ "$#" -eq 1 ]; then
    for table in "$REPO"/App/Resources/*.xcstrings; do
        [ "$table" != "$CATALOG" ] || continue
        outputs="$(xcrun xcstringstool compile "$table" --dry-run --output-directory "$APP/Contents/Resources")"
        [ -n "$outputs" ] || die "no compiled resources expected for $table"
        while IFS= read -r file; do
            [ -s "$file" ] || missing="$missing $(basename "$(dirname "$file")")/$(basename "$file")"
        done <<< "$outputs"
    done
fi

if [ -n "$missing" ]; then
    # The caller exports DERIVED_DATA, so name the directory rather than printing
    # a shell expansion the reader has to resolve. It used to print
    # `${DERIVED_DATA:-/tmp/duo-dd}` literally, which a reader pastes into a shell
    # where that variable is unset — so the fix deleted a fixed path that the
    # build being complained about need never have used.
    if [ -n "${DERIVED_DATA:-}" ]; then
        remedy="rm -rf \"$DERIVED_DATA\" && make install"
    else
        remedy="rm -rf the derived-data directory this build used, then make install"
    fi
    die "the string catalog did not compile into this build — missing or empty:$missing

   Affected strings can fall back to English.
   This is what an incremental build does after Localizable.xcstrings changes.
   Delete the derived-data directory and build again:

       $remedy"
fi

printf '   %s\n' "$langs"
