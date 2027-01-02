#!/usr/bin/env python3
"""Hold each string catalog and its callers to the same set of keys.

A localizable key is a string the compiler builds from the literal *and* the
format specifier of every interpolated value: an `Int` becomes `%lld`, a
`String` becomes `%@`. Miss that by one character and the lookup finds nothing
and quietly renders the English source — inside a window where everything
around it is translated. That is exactly how the German Backups sheet came to
offer "Delete 49 (21.04 GB)" next to "Alle abwählen": the catalog said
`Delete %@ (%@)` where the runtime asks for `Delete %lld (%@)`.

Nothing else catches it. The build succeeds, `swift test` passes, and the
catalog reports every language "translated" — the key it translated is simply
one nobody asks for. So this compares the two sets directly:

  * a key the source asks for but the catalog lacks  -> renders English
  * a key the catalog carries but no source asks for -> dead weight, and
    indistinguishable from the first case to the next person reading the file

The source side is not guessed. `SWIFT_EMIT_LOC_STRINGS=YES` makes the Swift
compiler write a .stringsdata file per source file containing the exact keys it
emitted, with the file and line each came from — the same data Xcode's own
"Export Localizations" is built on, minus the XLIFF round-trip that rewrites
`%lld` back to `%@`.

The build runs into its own derived-data directory so it never invalidates the
one `make install` uses (the extra build setting would otherwise force a full
rebuild on every switch). The first run is a full build; later runs are
incremental.

Usage:  python3 scripts/check_localizable_keys.py [--derived-data DIR]
CI can supply LOCALIZABLE_DD and XCODE_MODULE_CACHE_PATH; local defaults
remain separate from the install build.
Exit:   0 when both sets agree, 1 otherwise.
"""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import re
import subprocess
import sys

from check_acceptance_coverage import translated_unit, unique

REPO = pathlib.Path(__file__).resolve().parent.parent
CATALOG = REPO / "App" / "Resources" / "Localizable.xcstrings"
PROJECT = REPO / "App" / "DuoUpdater.xcodeproj"
TABLE = "Localizable"

# Debug, not Release. The keys come out of the compiler's front end, so
# optimization changes nothing here: both builds emitted the same 544
# .stringsdata files and the same 584 keys (measured 2026-09-15). What Release
# does change is speed. Whole-module optimization gives each module a single
# compile task, so extra cores cannot help, and CI starts with an empty cache
# every run. Cold build on a 14-core Mac: Release 97 s, Debug 22 s. The only
# settings project.yml sets for Release alone are about signing, which is off for
# this build anyway. If `#if DEBUG` ever wraps user-facing strings, this choice
# needs another look.
CONFIGURATION = "Debug"

# Keys the catalog is expected to carry without a source site. Keep this list
# empty unless there is a real reason: every entry here is a key that no test
# can prove still works.
ALLOWED_UNREACHABLE: set[str] = set()

# `Text("\(a) · \(b)")` is a localizable key as far as the compiler is
# concerned, but "%@ · %@" holds no words — there is nothing for a translator
# to do with it, and demanding a catalog entry would be busywork that hides the
# keys that matter. Anything with a letter left after the specifiers are
# removed is real copy and must be in the catalog.
SPECIFIER = re.compile(r"%(?:\d+\$)?(?:lld|ld|l?[dfsu@]|%)")


def has_words(key: str) -> bool:
    return any(ch.isalpha() for ch in SPECIFIER.sub("", key))


def build(derived_data: pathlib.Path) -> None:
    """Compile the app with loc-string emission on. Signing is off — this only
    needs the compiler's string metadata, so a fork without the Developer ID
    team can run the check too."""
    if not PROJECT.exists():
        sys.exit(
            f"✗ {PROJECT} is missing — run `xcodegen generate` in App/ first "
            "(scripts/install.sh does it for you)."
        )
    # Sparkle's embedding script finds BinaryDelta in this build's own
    # DerivedData/SourcePackages/artifacts. Keep that layout even when the test
    # and shipping builds share a different package checkout directory.
    cache_args = []
    if os.environ.get("XCODE_MODULE_CACHE_PATH"):
        cache_args.append("CLANG_MODULE_CACHE_PATH=" + os.environ["XCODE_MODULE_CACHE_PATH"])
    result = subprocess.run(
        [
            "xcodebuild",
            "-project", str(PROJECT),
            "-scheme", "DuoUpdater",
            "-configuration", CONFIGURATION,
            "-derivedDataPath", str(derived_data),
            *cache_args,
            "COMPILER_INDEX_STORE_ENABLE=NO",
            "SWIFT_EMIT_LOC_STRINGS=YES",
            "CODE_SIGNING_ALLOWED=NO",
            "CODE_SIGNING_REQUIRED=NO",
            "build",
        ],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        tail = "\n".join(result.stdout.splitlines()[-25:])
        sys.exit(f"✗ the extraction build failed:\n{tail}\n{result.stderr[-2000:]}")


def keys_from_source(derived_data: pathlib.Path) -> dict[tuple[str, str], dict[str, int]]:
    """Keep every source file. Two features can request the same spelling."""
    found = {}
    # Only this configuration's intermediates. Each configuration writes its own
    # copy (Build/Intermediates.noindex/<project>.build/<Configuration>/…), and
    # every local cache made before the switch to Debug still holds a Release
    # copy. Once the source moves on, those stale keys would hide a dead
    # catalog entry or make a deleted key look missing.
    pattern = f"Build/Intermediates.noindex/*.build/{CONFIGURATION}/**/*.stringsdata"
    for path in derived_data.glob(pattern):
        data = json.loads(path.read_text(encoding="utf-8"))
        source = data.get("source", "")
        try:
            source = str((REPO / source).resolve().relative_to(REPO))
        except ValueError:
            pass
        for table, entries in data.get("tables", {}).items():
            for entry in entries:
                if "key" in entry:
                    sites = found.setdefault((table, entry["key"]), {})
                    sites[source] = entry.get("location", {}).get("startingLine", 0)
    return found


def translated(localization):
    """The compiler also accepts empty strings and incomplete plural tables."""
    if not isinstance(localization, dict) or not ("stringUnit" in localization or "variations" in localization):
        return False
    if "stringUnit" in localization and not translated_unit(localization["stringUnit"]):
        return False
    if "variations" in localization:
        variations = localization["variations"]
        if not isinstance(variations, dict) or not variations:
            return False
        for kind, forms in variations.items():
            if not isinstance(forms, dict) or not forms or (kind == "plural" and "other" not in forms):
                return False
            if not all(translated(form) for form in forms.values()):
                return False
    substitutions = localization.get("substitutions", {})
    return isinstance(substitutions, dict) and all(translated(sub) for sub in substitutions.values())


def feature_coverage(source, catalogs):
    """A named table must trigger every suite that covers one of its callers."""
    owners = {}
    scripts = REPO / "scripts"
    for mapping in [*scripts.glob("acceptance/*/TEST_MAPPING"), scripts / "scan-folders/TEST_MAPPING"]:
        for path in json.loads(mapping.read_text(encoding="utf-8"), object_pairs_hook=unique)["paths"]:
            owners.setdefault(path, set()).add(mapping.parent.name)
    default = catalogs[TABLE]
    language = default["sourceLanguage"]
    required = {lang for entry in default["strings"].values()
                for lang in entry.get("localizations", {})} - {language}
    for table, catalog in catalogs.items():
        if table == TABLE:
            continue
        path = str((CATALOG.parent / (table + ".xcstrings")).relative_to(REPO))
        if catalog["sourceLanguage"] != language or not catalog["strings"]:
            yield f"{path} needs entries in the app's source language"
        for key, entry in catalog["strings"].items():
            locales = entry.get("localizations", {})
            if set(locales) - {language} != required:
                yield f"{path} needs the app's translation languages for {key!r}"
            for lang, value in locales.items():
                if not translated(value):
                    yield f"{path} needs a complete translation for {key!r} in {lang}"
        callers = {file for (name, key), sites in source.items() if name == table for file in sites}
        for file in sorted(callers):
            suites = owners.get(file, set())
            if not suites or not suites.issubset(owners.get(path, set())):
                yield f"Map {path} to every acceptance suite for {file}"


def report(title: str, detail: str, rows: list[str]) -> None:
    print(f"\n✗ {title}")
    print(f"  {detail}")
    for row in rows:
        print(f"    {row}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--derived-data",
        default=None,
        help="where to build (kept separate from the install build's cache); "
        "defaults to a per-checkout path under /tmp",
    )
    args = parser.parse_args()
    # A per-checkout path, not a fixed one. `make test` runs this in every
    # worktree, and this repo keeps a couple of dozen open, so a shared cache is
    # the likeliest of all of them to be built twice at once — CLAUDE.md records
    # the resulting `database is locked` as something to recognise rather than
    # something to prevent. See scripts/derived_data_path.py.
    derived_data = pathlib.Path(
        args.derived_data or os.environ.get("LOCALIZABLE_DD")
        or subprocess.run(
            [sys.executable, str(REPO / "scripts" / "derived_data_path.py"),
             "loc-check", str(REPO)],
            capture_output=True, text=True, check=True,
        ).stdout.strip()
    )

    build(derived_data)
    return check(derived_data)


def check(derived_data: pathlib.Path) -> int:
    source = keys_from_source(derived_data)
    if not source:
        sys.exit(
            f"✗ no .stringsdata under {derived_data} — the build emitted no "
            "localizable keys at all, which means this check is testing nothing."
        )

    # The legacy shared table always triggers its full mapping. Keep its
    # existing parser. Only named tables can route changes by language set.
    catalogs = {TABLE: json.loads(CATALOG.read_text(encoding="utf-8"))}
    for path in CATALOG.parent.rglob("*.xcstrings"):
        if path.parent != CATALOG.parent:
            sys.exit(f"Keep feature catalogs directly in App/Resources: {path.name}")
        if path != CATALOG:
            catalogs[path.stem] = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique)
    catalog = {(table, key) for table, data in catalogs.items() for key in data["strings"]}

    missing = sorted(k for k in set(source) - catalog if k[0] != TABLE or has_words(k[1]))
    unreachable = sorted(catalog - set(source) - {(TABLE, key) for key in ALLOWED_UNREACHABLE})
    gaps = list(feature_coverage(source, catalogs))

    if missing:
        report(
            f"{len(missing)} key(s) the source asks for are not in the catalog",
            "These render their English source in every language.",
            [f"{file}:{line}  {table}: {key!r}" for table, key in missing
             for file, line in source[table, key].items()],
        )
    if unreachable:
        report(
            f"{len(unreachable)} key(s) in the catalog no source site asks for",
            "Translated, never shown. Usually a specifier that does not match "
            "the call site — an Int argument spelled %@ instead of %lld.",
            [f"{table}: {key!r}" for table, key in unreachable],
        )
    if gaps:
        report("Incomplete feature catalog coverage", "Check the languages and TEST_MAPPING files.", gaps)
    if missing or unreachable or gaps:
        return 1

    print(f"✓ localizable keys agree — {len(catalog)} in {len(catalogs)} catalog(s), all reachable")
    return 0


if __name__ == "__main__":
    sys.exit(main())
