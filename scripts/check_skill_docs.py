#!/usr/bin/env python3
"""Repository skills ship twice (`.claude/skills/` and `.agents/skills/`) and
quote the code. Keep both runtimes' copies and their links honest.

Three failures this guards against:

1. **The two skill trees diverge.** `.claude/skills/` and `.agents/skills/`
   serve the same skills to Claude Code and Codex/cross-tool runtimes. Both
   trees are enumerated completely (all skills, references, and helper scripts)
   so adding a skill or reference page on one side only, drifting content, or
   dropping a script's executable bit fails immediately.

2. **Relative links inside split skills break.** Skills split detailed material
   into `references/*.md` and cross-link sibling skills. Every relative `.md`
   link must resolve to an existing file.

3. **The documented parameter count rots.** Each fragile-recipe reference page
   states how many parameters the corresponding initializer takes so readers
   know the page is a partial tour.
"""

import os
import re
import stat
import sys

CLAUDE_ROOT = ".claude/skills"
AGENTS_ROOT = ".agents/skills"

# (reference page relative to repo root, source file, initializer opening line).
# The opening line is matched literally rather than by regex so nested types'
# initializers (`VendorInstallSpec`, `RequestBody`, `VendorHostRequirement`) are
# never counted by mistake.
COUNTED = [
    (f"{CLAUDE_ROOT}/fragile-recipe/references/vendor-probe-recipe.md",
     "DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/VendorProbeRecipe.swift",
     "public init(\n        bundleID: String,\n        url: URL,"),
    (f"{CLAUDE_ROOT}/fragile-recipe/references/changelog-recipe.md",
     "DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/ChangelogRecipe.swift",
     "public init(\n        bundleID: String,\n        source: URL,"),
]

CLAIM = re.compile(r"takes \*\*(\d+)\*\* parameters")
# Parameters are one indent inside `public init(`, i.e. eight spaces. Anything
# deeper belongs to a default value spanning lines and is not a parameter.
PARAM = re.compile(r"^ {8}(\w+):", re.M)
MD_LINK = re.compile(r"\]\(([^)#\s]+\.md)(?:#[^)\s]*)?\)")
IGNORED_DIRS = {"__pycache__"}
IGNORED_FILES = {".DS_Store"}


def read_bytes(path):
    with open(path, "rb") as handle:
        return handle.read()


def read_text(path):
    with open(path, encoding="utf-8") as handle:
        return handle.read()


def is_executable(path):
    return bool(os.stat(path).st_mode & stat.S_IXUSR)


def tree(root):
    """Every non-junk file under `root`, as paths relative to it."""
    if not os.path.isdir(root):
        return set()
    found = set()
    for base, dirs, names in os.walk(root):
        dirs[:] = [d for d in dirs if d not in IGNORED_DIRS]
        for name in names:
            if name in IGNORED_FILES:
                continue
            found.add(os.path.relpath(os.path.join(base, name), root))
    return found


def declared_parameters(source_path, opening):
    body = read_text(source_path)
    start = body.find(opening)
    if start < 0:
        return None, f"{source_path}: cannot find the initializer this check counts"
    end = body.find(") {", start)
    if end < 0:
        return None, f"{source_path}: initializer at offset {start} is unterminated"
    return PARAM.findall(body[start:end]), None


def check_links(root, claude_root, rel_files, problems):
    """Every relative markdown link inside a skill resolves to an existing file."""
    for rel in rel_files:
        if not rel.endswith(".md"):
            continue
        path = os.path.join(claude_root, rel)
        text = read_text(path)
        for target in MD_LINK.findall(text):
            if target.startswith(("http://", "https://", "file://", "/")):
                continue
            resolved = os.path.normpath(os.path.join(os.path.dirname(path), target))
            if not os.path.isfile(resolved):
                rel_path = os.path.relpath(path, root)
                problems.append(
                    f"{rel_path}: broken relative link `{target}` "
                    f"(resolved to {os.path.relpath(resolved, root)})"
                )


def check(root=".", counted=COUNTED):
    """Run all checks under `root`. Returns `(problems, mirrored_count, counts)`."""
    problems = []
    claude_dir = os.path.join(root, CLAUDE_ROOT)
    agents_dir = os.path.join(root, AGENTS_ROOT)

    claude_files = tree(claude_dir)
    agents_files = tree(agents_dir)

    for name in sorted(claude_files - agents_files):
        problems.append(
            f"{AGENTS_ROOT}/{name}: missing — {CLAUDE_ROOT}/{name} has no "
            "counterpart; both runtimes get the same skills"
        )
    for name in sorted(agents_files - claude_files):
        problems.append(
            f"{CLAUDE_ROOT}/{name}: missing — {AGENTS_ROOT}/{name} has no "
            "counterpart; both runtimes get the same skills"
        )

    mirrored = sorted(claude_files & agents_files)
    for name in mirrored:
        c_path = os.path.join(claude_dir, name)
        a_path = os.path.join(agents_dir, name)
        if read_bytes(c_path) != read_bytes(a_path):
            problems.append(
                f"{AGENTS_ROOT}/{name}: has drifted from {CLAUDE_ROOT}/{name} — "
                "both runtimes must stay identical; mirror one over the other"
            )
        elif is_executable(c_path) != is_executable(a_path):
            problems.append(
                f"{AGENTS_ROOT}/{name}: executable bit disagrees with "
                f"{CLAUDE_ROOT}/{name}"
            )

    if not mirrored:
        problems.append(
            f"{CLAUDE_ROOT} and {AGENTS_ROOT} share no files — one of them "
            "moved or was renamed, and this check would otherwise pass vacuously"
        )

    check_links(root, claude_dir, mirrored, problems)

    counts = []
    for page_rel, source_rel, opening in counted:
        page = os.path.join(root, page_rel)
        source = os.path.join(root, source_rel)
        if not os.path.isfile(page):
            problems.append(f"{page_rel}: missing counted reference page")
            continue
        if not os.path.isfile(source):
            problems.append(f"{source_rel}: missing counted source file")
            continue
        params, failure = declared_parameters(source, opening)
        if failure:
            problems.append(failure)
            continue
        counts.append(str(len(params)))
        claim = CLAIM.search(read_text(page))
        if not claim:
            problems.append(
                f"{page_rel}: no 'takes **N** parameters' line. That sentence is what "
                "tells the reader the page is partial; without it the tour reads "
                "as the whole API"
            )
        elif int(claim.group(1)) != len(params):
            problems.append(
                f"{page_rel}: says the initializer takes {claim.group(1)} parameters; "
                f"{source_rel} declares {len(params)}"
            )

    return problems, len(mirrored), counts


def main():
    problems, mirrored_count, counts = check(".")
    if problems:
        print("✗ skill docs disagree with the code or with each other:")
        for problem in problems:
            print(f"    {problem}")
        return 1

    count_str = " / ".join(counts)
    print(
        f"✓ skill docs consistent — {mirrored_count} files mirrored across "
        f"{CLAUDE_ROOT} and {AGENTS_ROOT}, relative links resolve, "
        f"documented parameter counts ({count_str}) match the initializers"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
