"""Build complete localized What's New documents from the release notes."""
import argparse
import datetime
import re
from pathlib import Path

VERSION = r"[0-9][0-9A-Za-z.\-]*"
SOURCE = re.compile(rf"^## ({VERSION})[ \t]*$", re.M)
PUBLISHED = re.compile(rf"^## \[({VERSION})\](?: - (\d{{4}}-\d{{2}}-\d{{2}}))?$", re.M)
CATEGORIES = ("Added", "Changed", "Deprecated", "Removed", "Fixed", "Security")


def sections(path):
    parts = SOURCE.split(path.read_text())
    entries = dict(zip(parts[1::2], (s.strip() for s in parts[2::2])))
    if len(entries) != len(parts[1::2]):
        raise ValueError(f"duplicate version in {path}")
    return entries


def check_notes(body, *, translated=False):
    category = None
    seen = set()
    groups = []
    bullets = 0
    for line in body.splitlines():
        if not line.strip():
            continue
        if line.startswith("### "):
            if category and not bullets:
                raise ValueError(f"empty {category} section")
            previous = category
            if previous:
                groups.append(bullets)
            category = line[4:].strip()
            if not category or category in seen or (not translated and category not in CATEGORIES):
                raise ValueError(f"unexpected or duplicate category: {category}")
            if not translated and previous and CATEGORIES.index(category) < CATEGORIES.index(previous):
                raise ValueError(f"{category} should come before {previous}")
            seen.add(category)
            bullets = 0
        elif category and line.startswith("- ") and line[2:].strip():
            bullets += 1
        elif not (bullets and line.startswith("  ")):
            raise ValueError(f"expected a category and a user-facing bullet: {line}")
    if not bullets:
        raise ValueError("release needs at least one categorized change")
    return [*groups, bullets]


def require_source_versions(english, dates):
    missing = dates.keys() - english.keys()
    if missing:
        raise ValueError(f"release sources are missing published versions: {sorted(missing)}")


def generate(root, dates, output):
    english = sections(root / "CHANGELOG.md")
    require_source_versions(english, dates)
    output.mkdir(parents=True, exist_ok=True)
    sources = {"en": english}
    for path in sorted((root / "changelog").glob("*.md")):
        sources[path.stem] = sections(path)
    for locale, translated in sources.items():
        document = ["# Changelog"]
        for version, original in english.items():
            if version not in dates:
                continue  # Release preparation may already describe a future version.
            date = dates[version]
            heading = f"## [{version}]" + (f" - {date}" if date else "")
            document.extend([heading, translated.get(version) or original])
        (output / f"{locale}.md").write_text("\n\n".join(document) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("version")
    parser.add_argument("--refresh", action="store_true", help="regenerate localized documents after editing a published translation")
    parser.add_argument("--check-file", type=Path, help="verify supplied notes match the release section")
    parser.add_argument("--published-at")
    parser.add_argument("--publish-to", type=Path, help="output directory in the appcast checkout")
    parser.add_argument("--notes-file", type=Path, help="write the release section for GitHub and Sparkle")
    args = parser.parse_args()
    notes = sections(args.root / "CHANGELOG.md")
    if args.version not in notes:
        parser.error(f"missing release notes for {args.version}")
    source_history = args.root / "changelog/published"
    destination = args.publish_to or source_history
    index = destination / "en.md"
    if not index.exists():
        index = source_history / "en.md"
    dates = dict(PUBLISHED.findall(index.read_text()))
    if not dates:
        parser.error(f"no published versions in {index}")
    require_source_versions(notes, dates)
    # Already-shipped prose can be republished without rewriting history.
    if args.version not in dates or notes[args.version].startswith("### "):
        layout = check_notes(notes[args.version])
        for path in (args.root / "changelog").glob("*.md"):
            localized = sections(path).get(args.version)
            if localized is not None and check_notes(localized, translated=True) != layout:
                parser.error(f"{path}: categories or bullet counts differ from English")
    if args.check_file and args.check_file.read_text().strip() != notes[args.version]:
        parser.error(f"{args.check_file} differs from the curated section for {args.version}")
    if args.refresh and args.version not in dates:
        parser.error(f"{args.version} has not been published yet")
    if args.notes_file:
        args.notes_file.write_text(notes[args.version] + "\n")
    if args.published_at:
        timestamp = datetime.datetime.fromisoformat(args.published_at.replace("Z", "+00:00"))
        if timestamp.tzinfo is None:
            parser.error("published_at needs a time zone")
        dates[args.version] = timestamp.astimezone(datetime.timezone.utc).date().isoformat()
    if args.published_at or args.refresh:
        generate(args.root, dates, destination)
