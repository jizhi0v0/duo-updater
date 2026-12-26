#!/usr/bin/env python3
"""Print complete Swift function bodies from a repository file or commit."""

import argparse
import os
from pathlib import Path
import re
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
DECL = re.compile(
    rb'\(func_decl .*?range=\[<stdin>:(\d+):(\d+) - line:(\d+):(\d+)\] [^"]*"([^("]+)\('
)
ATTR = re.compile(rb"\(\w+_attr range=\[<stdin>:(\d+):(\d+)")


def declaration_column(nodes, index, line, column):
    # Swift lists modifiers as direct children, sometimes in reverse order.
    indent = len(nodes[index]) - len(nodes[index].lstrip())
    for i in range(index + 1, len(nodes)):
        child = nodes[i].lstrip()
        depth = len(nodes[i]) - len(child)
        if depth <= indent:
            break
        if depth == indent + 2:
            attr = ATTR.match(child)
            if not attr:
                break
            if int(attr[1]) == line:
                column = min(column, int(attr[2]))
    return column


def read_source(path, rev):
    if path.is_absolute() or ".." in path.parts or path.suffix != ".swift":
        raise ValueError("expected a repository-relative .swift path")
    if rev is not None:
        env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        commit = subprocess.check_output(
            ["git", "rev-parse", "--verify", "--end-of-options", rev + "^{commit}"], cwd=ROOT, env=env
        ).decode().strip()
        return subprocess.check_output(["git", "cat-file", "blob", f"{commit}:{path}"], cwd=ROOT, env=env)
    local = (ROOT / path).resolve()
    if not local.is_relative_to(ROOT):
        raise ValueError("file resolves outside the repository")
    return local.read_bytes()


def extract(source, names):
    parsed = subprocess.run(
        ["swiftc", "-frontend", "-dump-parse", "-"], input=source, capture_output=True
    )
    if parsed.returncode:
        raise ValueError("Swift parse failed. Check syntax with swiftc -frontend -parse.")
    lines = source.split(b"\n")
    found = {name: 0 for name in names}
    snippets = []
    nodes = parsed.stdout.splitlines()
    for index, node in enumerate(nodes):
        node = node.lstrip()
        if not node.startswith(b"(func_decl "):
            continue
        match = DECL.match(node)
        if not match:
            raise ValueError("unsupported swiftc func_decl format")
        name = match[5].decode()
        if name not in found:
            continue
        start, column, end, last = map(int, match.groups()[:4])
        if not (1 <= start <= end <= len(lines)
                and re.match(rb"(?:func|static|class)\b", lines[start - 1][column - 1:])
                and lines[end - 1][last - 1:last] == b"}"):
            raise ValueError(f"{name}: unsupported function range or missing body. Read the file.")
        body = lines[start - 1:end]
        body[-1] = body[-1][:last]
        column = declaration_column(nodes, index, start, column)
        # Built-in attributes such as @available can start at the name in dump-parse.
        if column > 1 and body[0][column - 2:column - 1] == b"@":
            column -= 1
        if re.search(rb"[;{}]", body[0][:column - 1]):
            body[0] = body[0][column - 1:]
        snippets.append((f"// {name} L{start}-{end}", b"\n".join(body) + b"\n"))
        found[name] += 1

    # dump-parse can omit conditional branches. Ambiguous text (including
    # examples in comments) calls for reading the surrounding source.
    for name, count in found.items():
        pattern = rb"\bfunc\s+`?" + re.escape(name.encode()) + rb"`?\s*[(<]"
        if len(re.findall(pattern, source)) != count:
            raise ValueError(f"{name}: declarations differ from swiftc output. Read all branches.")
        if not count:
            raise ValueError(f"function not found: {name}")
    return snippets


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rev", metavar="REF")
    parser.add_argument("--max-bytes", type=int, default=8192)
    parser.add_argument("file", type=Path, metavar="FILE.swift")
    parser.add_argument("names", nargs="+", metavar="FUNC")
    args = parser.parse_args()
    try:
        snippets = extract(read_source(args.file, args.rev), args.names)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
    output = b"".join(label.encode() + b"\n" + body for label, body in snippets)
    if len(output) > args.max_bytes:
        for label, _ in snippets:
            print(label, file=sys.stderr)
        sys.exit(f"Request fewer functions or use --max-bytes {len(output)}.")
    sys.stdout.buffer.write(output)


if __name__ == "__main__":
    main()
