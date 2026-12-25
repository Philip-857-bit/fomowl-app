#!/usr/bin/env python3
"""Fail CI when hand-written Dart files grow past the size budget.

Rules:
  * A file not in the baseline must stay at or below MAX_LINES.
  * A file in the baseline must not grow beyond its recorded line count.
    (Shrinking is always allowed; run with --update to lower the baseline.)

Generated code is ignored. Baseline: scripts/file_size_baseline.json
Usage:
  python scripts/check_file_sizes.py            # check
  python scripts/check_file_sizes.py --update   # rewrite baseline (only lowers
                                                # existing entries / adds none
                                                # unless --init is also given)
  python scripts/check_file_sizes.py --init     # create baseline from scratch
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

MAX_LINES = 1500
ROOT = Path(__file__).resolve().parent.parent
LIB = ROOT / "lib"
BASELINE = Path(__file__).resolve().parent / "file_size_baseline.json"
IGNORE = re.compile(
    r"(^|/)app_localizations.*\.dart$|frb_generated.*\.dart$|\.g\.dart$|\.freezed\.dart$"
)


def measure() -> dict[str, int]:
    sizes: dict[str, int] = {}
    for path in LIB.rglob("*.dart"):
        rel = path.relative_to(ROOT).as_posix()
        if IGNORE.search(rel):
            continue
        with path.open("r", encoding="utf-8", errors="replace") as handle:
            sizes[rel] = sum(1 for _ in handle)
    return sizes


def load_baseline() -> dict[str, int]:
    if not BASELINE.exists():
        return {}
    return json.loads(BASELINE.read_text(encoding="utf-8"))


def write_baseline(data: dict[str, int]) -> None:
    ordered = dict(sorted(data.items(), key=lambda item: (-item[1], item[0])))
    BASELINE.write_text(json.dumps(ordered, indent=2) + "\n", encoding="utf-8")


def main(argv: list[str]) -> int:
    sizes = measure()
    baseline = load_baseline()

    if "--init" in argv:
        write_baseline({p: n for p, n in sizes.items() if n > MAX_LINES})
        print(f"Baseline written with {sum(1 for n in sizes.values() if n > MAX_LINES)} files.")
        return 0

    if "--update" in argv:
        updated = {p: min(n, baseline[p]) for p, n in sizes.items() if p in baseline and n > MAX_LINES}
        write_baseline(updated)
        print(f"Baseline updated: {len(updated)} files remain over {MAX_LINES} lines.")
        return 0

    errors: list[str] = []
    for path, lines in sorted(sizes.items()):
        allowed = baseline.get(path, MAX_LINES)
        if lines > allowed:
            kind = "grew past its baseline" if path in baseline else f"exceeds {MAX_LINES} lines"
            errors.append(f"  {path}: {lines} lines ({kind}; allowed {allowed})")

    if errors:
        print("File size budget exceeded:")
        print("\n".join(errors))
        print(
            "\nSplit the file or move code into a new module. If you shrank a "
            "baseline file, run: python scripts/check_file_sizes.py --update"
        )
        return 1

    print(f"File size check passed ({len(sizes)} files, {len(baseline)} baselined).")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
