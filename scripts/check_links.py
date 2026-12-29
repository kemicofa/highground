"""Check relative links and anchors in the repository's Markdown files.

External URLs are not fetched. Sources and relative links must stay inside the
repository and avoid symlinks. A Markdown anchor must match a heading or an
explicit HTML id/name. Missing or unreadable Markdown sources are reported.

    python3 scripts/check_links.py              # every tracked Markdown file
    python3 scripts/check_links.py README.md docs
"""
from __future__ import annotations

import argparse
import html
import os
from pathlib import Path
import re
import subprocess
import sys
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parent.parent
SKIPPED_DIRS = {".git", "dist", "node_modules", "graphify-out", "worktrees"}

FENCE = re.compile(r"^\s{0,3}(`{3,}|~{3,})")
HEADING = re.compile(r"^\s{0,3}(#{1,6})\s+(.*?)\s*#*\s*$")
SETEXT = re.compile(r"^\s{0,3}(=+|-+)\s*$")
LIST_ITEM = re.compile(r"^\s*(?:[-*+]|\d+[.)])\s")
INDENTED = re.compile(r"^(?: {4}|\t)")
INLINE_CODE = re.compile(r"(?<![\\`])(`+)(?!`)(.+?)(?<!`)\1(?!`)")
CODE_OR_COMMENT = re.compile(rf"{INLINE_CODE.pattern}|<!--.*?(?:-->|$)")
EMPHASIS = re.compile(r"(?<![\w*])(\*{1,3}|_{1,3})(?=\S)(.+?)(?<=\S)\1(?![\w*])")
INLINE_LINK = re.compile(r"!?\[(?:[^\[\]]|\[[^\[\]]*\])*\]\(\s*(<[^>]*>|[^\s()]*(?:\([^\s()]*\)[^\s()]*)*)(?:\s+[\"'(][^)]*)?\)")
REFERENCE = re.compile(r"^\s{0,3}\[[^\]]+\]:\s*(<[^>]*>|\S+)")
HTML_LINK = re.compile(r"<(?:a|img)\b[^>]*?\s(?:href|src)\s*=\s*[\"']([^\"']*)[\"']", re.I)
HTML_ID = re.compile(r"<[a-zA-Z][^>]*?\s(?:id|name)\s*=\s*[\"']([^\"']+)[\"']", re.I)
SCHEME = re.compile(r"^[a-zA-Z][a-zA-Z0-9+.-]*:")


def slug(text: str) -> str:
    """GitHub's heading anchor: rendered text without punctuation, lowercase, spaces to hyphens."""
    # A tag shown as inline code contributes its literal name.
    text = INLINE_CODE.sub(lambda match: html.escape(match[0]), text)
    text = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", text)
    text = re.sub(r"<[^>]+>", "", text)
    # Emphasis markers vanish when rendered; underscores inside words and code stay.
    parts = re.split(r"(`+[^`]*`+)", text)
    text = "".join(part if part.startswith("`") else EMPHASIS.sub(r"\2", EMPHASIS.sub(r"\2", part))
                   for part in parts)
    text = html.unescape(text).lower()
    return re.sub(r"[^\w\- ]", "", text).replace(" ", "-")


def strip_code(line: str) -> str:
    return INLINE_CODE.sub(lambda match: " " * len(match.group(0)), line)


def strip_comments(line: str, continuing: bool) -> tuple[str, bool]:
    """The first opener wins. A code example can contain a comment and vice versa."""
    if continuing:
        _, closed, line = line.partition("-->")
        if not closed:
            return "", True
    if "<!--" not in line:
        return line, False
    pending = False

    def replace(match: re.Match[str]) -> str:
        nonlocal pending
        if match[1]:
            return match[0]
        pending = not match[0][4:].endswith("-->")
        return ""

    visible = CODE_OR_COMMENT.sub(replace, line)
    return visible, pending


def scan(path: Path) -> tuple[list[tuple[int, str]], set[str]]:
    """Return (line, target) for each link outside code and comments, plus the file's lowercase anchors."""
    links: list[tuple[int, str]] = []
    anchors: set[str] = set()
    counts: dict[str, int] = {}
    fence = None
    comment = indented = in_list = False
    blank, previous = True, None

    def add_heading(text: str) -> None:
        base = slug(text)
        name, suffix = base, counts.get(base, 0)
        while name in counts:
            suffix += 1
            name = f"{base}-{suffix}"
        counts[base] = suffix
        counts[name] = 0
        anchors.add(name)

    for number, line in enumerate(path.read_text(encoding="utf-8-sig").splitlines(), 1):
        opened = FENCE.match(line)
        if fence:
            if opened and opened[1].startswith(fence) and not line[opened.end():].strip():
                fence = None
            continue
        if not comment:
            if INDENTED.match(line) and line.strip() and (blank or indented) and not in_list:
                indented, blank, previous = True, False, None
                continue
            indented = False
            if opened and (opened[1][0] == "~" or "`" not in line[opened.end():]):
                fence, blank, previous = opened[1], False, None
                continue
        line, comment = strip_comments(line, comment)
        if not line.strip():
            blank, previous = True, None
            continue
        if LIST_ITEM.match(line):
            in_list = True
        elif not line[0].isspace():
            in_list = False
        text = strip_code(line)
        anchors.update(name.lower() for name in HTML_ID.findall(text))
        heading = HEADING.match(line)
        if heading:
            add_heading(heading.group(2))
        elif SETEXT.match(line) and previous is not None:
            add_heading(previous)
        reference = REFERENCE.match(text)
        if reference:
            links.append((number, reference.group(1)))
        links.extend((number, match.group(1)) for match in INLINE_LINK.finditer(text))
        links.extend((number, match.group(1)) for match in HTML_LINK.finditer(text))
        paragraph = not (heading or LIST_ITEM.match(line) or line.lstrip().startswith(("|", ">", "<")))
        blank, previous = False, line.strip() if paragraph else None
    return links, anchors


def local_path(root: Path, path: Path, *, source: bool = False) -> Path:
    """Check each component before opening it or reducing a later '..'."""
    if not path.is_relative_to(root):
        raise ValueError("leaves the repository")
    current = root
    for part in path.relative_to(root).parts:
        if part == "..":
            if current == root:
                raise ValueError("leaves the repository")
            current = current.parent
            continue
        if "\0" in part:
            raise ValueError("contains a null byte")
        current /= part
        if current.is_symlink():
            hint = "" if source else "; link its source path"
            raise ValueError(f"passes through symlink {current.relative_to(root).as_posix()}{hint}")
    return current


def markdown_files(root: Path, selected: list[str], problems: list[str]) -> list[Path]:
    if not selected:
        try:
            output = subprocess.check_output(
                ["git", "-C", str(root), "ls-files", "-z", "--", "*.md"], stderr=subprocess.DEVNULL)
            selected = [os.fsdecode(name) for name in output.split(b"\0") if name]
        except (OSError, subprocess.CalledProcessError):
            selected = ["."]

    files: set[Path] = set()

    def collect(name: str) -> None:
        try:
            path = local_path(root, root / name, source=True)
        except ValueError as problem:
            problems.append(f"{name}: source {problem}")
            return
        if path.is_dir():
            for parent, directories, names in os.walk(path):
                directories[:] = sorted(d for d in directories if d not in SKIPPED_DIRS)
                for filename in sorted(names):
                    if filename.endswith(".md"):
                        collect((Path(parent) / filename).relative_to(root).as_posix())
        elif not path.is_file():
            problems.append(f"{name}: missing source")
        elif path.suffix != ".md":
            problems.append(f"{name}: expected a Markdown source")
        else:
            files.add(path)

    for name in selected:
        collect(name)
    return sorted(files)


def check(root: Path, selected: list[str] | None = None) -> list[str]:
    root = root.resolve()
    problems: list[str] = []
    files = markdown_files(root, selected or [], problems)
    anchors: dict[Path, set[str] | None] = {}

    def read(path: Path) -> list[tuple[int, str]]:
        try:
            found, anchors[path] = scan(path)
            return found
        except (OSError, UnicodeError):
            problems.append(f"{path.relative_to(root).as_posix()}: cannot read Markdown source")
            anchors[path] = None
            return []

    links = {path: read(path) for path in files}
    for path, found in links.items():
        shown = path.relative_to(root).as_posix()
        for number, raw in found:
            target = raw[1:-1] if raw.startswith("<") else raw
            if not target or SCHEME.match(target) or target.startswith("//"):
                continue
            location, _, anchor = target.partition("#")
            location = unquote(location.split("?", 1)[0])
            if location.startswith("/"):
                destination = root / location.lstrip("/")
            else:
                destination = path.parent / location if location else path
            try:
                normalized = local_path(root, destination)
            except ValueError as problem:
                problems.append(f"{shown}:{number}: {target} {problem}")
                continue
            if not normalized.exists():
                problems.append(f"{shown}:{number}: missing {target}")
                continue
            if anchor and normalized.suffix == ".md" and normalized.is_file():
                if normalized not in anchors:
                    read(normalized)
                headings = anchors[normalized]
                if headings is not None and unquote(anchor).lower() not in headings:
                    problems.append(f"{shown}:{number}: no heading for #{anchor} in {target or shown}")
    return problems


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("paths", nargs="*", help="Markdown files or directories (default: tracked files)")
    parser.add_argument("--root", type=Path, default=ROOT, help=argparse.SUPPRESS)
    args = parser.parse_args(argv)
    problems = check(args.root, args.paths)
    for problem in problems:
        print(problem)
    if problems:
        print(f"{len(problems)} broken link(s).", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
