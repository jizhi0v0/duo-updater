#!/usr/bin/env python3
"""The Settings text that names the digest-only apps must name exactly those apps.

Run by `make test`.

    python3 scripts/check_digest_only_names.py

The toggle "Allow one-click updates for apps without a developer signature"
(App/Sources/Settings/GeneralSettingsPage.swift) lists by name the apps whose
GitHub rule installs through `.publishedDigestOnly`. A user decides whether to
turn it on from that list. Onboarding a digest-only app without adding its name
leaves the list false, and nothing else notices: the text is not in the
onboarding's diff, and on 2026-10-14 the Claude review, replayed at high and at
xhigh on the Lokii and disktree onboardings, missed it both times
(bench/onboarding/results/review-replay.yml).

A recipe is matched to a listed name by its GitHub repository name, ignoring
case. When an app's name differs from its repository's, add the full repository slug to ALIASES.
Every translation in Localizable.xcstrings must carry the same names, and no
other app's: a translation still naming an app the English text dropped is the
same stale list. "Other app" means any recipe's repository name, as a whole
word; GENERIC lists repository names that are ordinary words.
"""

import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
RECIPES = ROOT / "DuoUpdaterCore/Sources/DuoUpdaterCore/Recipes"
SETTINGS = ROOT / "App/Sources/Settings/GeneralSettingsPage.swift"
XCSTRINGS = ROOT / "App/Resources/Localizable.xcstrings"
MARKER = "only ad-hoc signed"
# repository owner/name (lowercase) -> the name the Settings text uses
ALIASES: dict[str, str] = {
    "maotoumao/musicfreedesktop": "MusicFree",
    "nextalone/nagram-qt": "Nagram Desktop",
    "openmouse-project/desktop": "OpenMouse Desktop",
    "z7786/wenxi": "AsterLink",
}
# repository names that are ordinary words in the translations ("app")
GENERIC = {"app"}


def strip_comments(swift: str) -> str:
    """Drop `//` comments, leaving string literals (which may contain `//`) alone."""
    out = []
    for line in swift.splitlines():
        in_str = False
        cut = len(line)
        i = 0
        while i < len(line):
            c = line[i]
            if c == '"' and (i == 0 or line[i - 1] != "\\"):
                in_str = not in_str
            elif not in_str and line.startswith("//", i):
                cut = i
                break
            i += 1
        out.append(line[:cut])
    return "\n".join(out)


def digest_only_repos(sources: dict[str, str]) -> dict[str, str]:
    """Repository owner/name (lowercase) -> recipe file for every digest-only rule."""
    found = {}
    for name, text in sources.items():
        code = strip_comments(text)
        for m in re.finditer(r"\.publishedDigestOnly\b", code):
            repos = re.findall(r'\bowner:\s*"([^"]+)"\s*,\s*repo:\s*"([^"]+)"', code[:m.start()])
            if not repos:
                raise SystemExit(f"{name}: `.publishedDigestOnly` with no GitHub owner and repo before it")
            owner, repo = repos[-1]
            found[f"{owner}/{repo}".lower()] = name
    return found


def all_repo_names(sources: dict[str, str]) -> set[str]:
    """Every rule's repository name (lowercase), the apps a translation could name."""
    names = set()
    for text in sources.values():
        names |= {r.lower() for r in re.findall(r'\brepo:\s*"([^"]+)"', strip_comments(text))}
    return names - GENERIC


def names_in(text: str, candidates: set[str]) -> list[str]:
    return sorted(c for c in candidates
                  if re.search(r"(?<![\w-])" + re.escape(c) + r"(?![\w-])", text, re.IGNORECASE))


def listed_names(swift: str) -> tuple[str, list[str]]:
    """The literal that carries MARKER, and the names it lists between dashes."""
    for literal in re.findall(r'"((?:[^"\\]|\\.)*)"', swift):
        if MARKER in literal:
            m = re.search(MARKER + r" — (.+?) —", literal)
            if not m:
                raise SystemExit(f"{SETTINGS.relative_to(ROOT)}: can't find the ' — names — ' list in: {literal}")
            return literal, [n.strip() for n in re.split(r",| and ", m.group(1)) if n.strip()]
    raise SystemExit(f"{SETTINGS.relative_to(ROOT)}: no string literal contains {MARKER!r}")


def problems(repos: dict[str, str], literal: str, names: list[str], xcstrings: dict,
             universe: set[str] = frozenset()) -> list[str]:
    out = []
    wanted = {ALIASES.get(slug, slug.split("/", 1)[1]): file for slug, file in repos.items()}
    have = {n.lower(): n for n in names}
    for want, recipe in sorted(wanted.items()):
        if want.lower() not in have:
            out.append(f"{recipe} installs digest-only, but the Settings text doesn't name it "
                       f"({SETTINGS.relative_to(ROOT)}: {', '.join(names)}). Add its name, "
                       f"or map its repository name in ALIASES.")
    for low, shown in sorted(have.items()):
        if low not in {w.lower() for w in wanted}:
            out.append(f"the Settings text names {shown!r}, but no recipe installs it digest-only")
    entry = xcstrings.get("strings", {}).get(literal)
    if entry is None:
        out.append(f"{XCSTRINGS.relative_to(ROOT)} has no entry keyed by the Settings text")
    else:
        for lang, loc in sorted(entry.get("localizations", {}).items()):
            value = loc.get("stringUnit", {}).get("value", "")
            missing = [n for n in names if n not in value]
            if missing:
                out.append(f"{XCSTRINGS.relative_to(ROOT)} [{lang}] doesn't name {', '.join(missing)}")
            # A listed name can itself contain another repository's name
            # (OpenMouse Desktop). Check the rest of the translation for extras.
            for alias in set(ALIASES.values()).intersection(names):
                value = value.replace(alias, "")
            # Sparkle is also an app. Exclude the framework pair in the
            # explanation once, keeping any extra list mention detectable.
            if "Sparkle or MyGo" in literal:
                value = re.sub(r"(?<![\w-])Sparkle\s+\w+\s+MyGo(?![\w-])", "", value, count=1)
            extra = names_in(value, set(universe) - have.keys())
            if extra:
                out.append(f"{XCSTRINGS.relative_to(ROOT)} [{lang}] still names {', '.join(extra)}, "
                           f"which the English text doesn't list")
    return out


def main() -> int:
    sources = {p.name: p.read_text() for p in sorted(RECIPES.glob("*.swift"))}
    repos = digest_only_repos(sources)
    literal, names = listed_names(SETTINGS.read_text())
    found = problems(repos, literal, names, json.loads(XCSTRINGS.read_text()), all_repo_names(sources))
    for p in found:
        print("✗ " + p)
    if found:
        return 1
    print(f"✓ digest-only apps named in Settings: {', '.join(names)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
