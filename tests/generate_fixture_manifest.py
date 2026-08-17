#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Kirill Sokolovsky
# SPDX-License-Identifier: GPL-3.0-or-later
"""Generate or verify the SHA-256 manifest for a committed test fixture."""

from __future__ import annotations

import argparse
import difflib
import hashlib
import sys
from pathlib import Path


MANIFEST_NAME = "SHA256SUMS"


def digest(path: Path) -> str:
    hasher = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            hasher.update(block)
    return hasher.hexdigest()


def generate(root: Path) -> str:
    entries: list[str] = []
    for path in sorted(root.rglob("*")):
        if not path.is_file() or path.name == MANIFEST_NAME:
            continue
        relative = path.relative_to(root).as_posix()
        entries.append(f"{digest(path)}  {relative}")
    return "\n".join(entries) + "\n"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("fixture", type=Path, help="fixture data directory")
    parser.add_argument(
        "--check",
        type=Path,
        metavar="MANIFEST",
        help="compare generated content with an existing manifest",
    )
    args = parser.parse_args(argv)

    if not args.fixture.is_dir():
        parser.error(f"fixture directory does not exist: {args.fixture}")
    generated = generate(args.fixture)
    if args.check is None:
        sys.stdout.write(generated)
        return 0

    try:
        recorded = args.check.read_text(encoding="utf-8")
    except OSError as exc:
        print(f"cannot read manifest {args.check}: {exc}", file=sys.stderr)
        return 2
    if generated == recorded:
        print(f"PASS: fixture manifest matches {args.check}")
        return 0

    print(f"fixture manifest is stale: {args.check}", file=sys.stderr)
    diff = difflib.unified_diff(
        recorded.splitlines(),
        generated.splitlines(),
        fromfile=str(args.check),
        tofile="generated",
        lineterm="",
    )
    for line in diff:
        print(line, file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
