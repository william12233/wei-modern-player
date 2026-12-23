#!/usr/bin/env python3
"""Extract one version's bullet list from CHANGELOG.md.

Usage: release_notes.py <version> [changelog_path]

The section heading must match the version exactly
(`## 0.1.4` / `## 0.1.4-preview.1`) and contain at least one
bullet. Missing section or empty bullets exit non-zero so CI
blocks packaging: every release ships a written change list,
never a bare version number (user requirement 2026-12-23).
"""
import re
import sys


def extract(text, version):
    heading = re.compile(r"^##\s+" + re.escape(version) + r"\s*$", re.M)
    match = heading.search(text)
    if not match:
        return None
    rest = text[match.end():]
    next_heading = re.search(r"^##\s+", rest, re.M)
    section = rest[:next_heading.start()] if next_heading else rest
    bullets = [
        line.rstrip()
        for line in section.splitlines()
        if line.strip().startswith(("- ", "* "))
    ]
    if not bullets:
        return None
    return "\n".join(bullets) + "\n"


def main(argv):
    if len(argv) < 2:
        raise SystemExit(__doc__)
    version = argv[1].lstrip("v")
    path = argv[2] if len(argv) > 2 else "CHANGELOG.md"
    with open(path, encoding="utf-8") as f:
        notes = extract(f.read(), version)
    if notes is None:
        raise SystemExit(
            f"CHANGELOG.md has no bullet section for {version}; "
            "write the change list before packaging"
        )
    sys.stdout.write(notes)


if __name__ == "__main__":
    main(sys.argv)
