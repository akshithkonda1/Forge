#!/usr/bin/env python3
"""Hardcoded design values may shrink, never grow.

Counts, per file, the literals that should be design tokens:

  Swift (ForgeSwift/, outside DesignSystem/ and tests)
    hex     Color(hex: "…") / Color(forgeHex: "…")
    rgb     Color(red: …) / UIColor(red: …)
    font    .font(.system(size: <number> …))

  Web (src/**/*.ts, src/**/*.tsx, outside tests)
    hex     #RRGGBB / #RGB
    rgb     rgb(…) / rgba(…)
    px      Tailwind arbitrary sizes such as p-[13px] or text-[0.8rem]

and compares them with scripts/design-literals-baseline.json. A file whose
count rises above its baseline, or a new file with any, fails. A count left
below its baseline also fails, so a removed literal cannot return under the
old number. Use a token instead: ForgePalette / Color.<token>, FDS.Icon /
ForgeDS.Icon, ForgeType, or a CSS variable from src/app/globals.css.

When you remove literals, lower the baseline in the same change:

    python3 scripts/check-design-literals.py --update

--update refuses to raise any count unless --allow-increase is given, so a
baseline bump is a visible decision in review.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASELINE = ROOT / "scripts" / "design-literals-baseline.json"

SWIFT_PATTERNS = {
    "hex": re.compile(r'Color\((?:hex|forgeHex):\s*"#?[0-9A-Fa-f]{3,8}"\)'),
    "rgb": re.compile(r"\b(?:UI)?Color\(\s*(?:\.sRGB,\s*)?red:\s*[0-9.]"),
    "font": re.compile(r"\.font\(\.system\(size:\s*[0-9]"),
}
WEB_PATTERNS = {
    "hex": re.compile(r"#(?:[0-9A-Fa-f]{6}|[0-9A-Fa-f]{3})\b"),
    "rgb": re.compile(r"\brgba?\("),
    "px": re.compile(r"-\[[0-9.]+(?:px|rem)\]"),
}


def _swift_files(root: Path) -> list[Path]:
    base = root / "ForgeSwift"
    if not base.exists():
        return []
    return sorted(
        path
        for path in base.rglob("*.swift")
        if "/DesignSystem/" not in path.as_posix()
        and "Tests" not in path.as_posix()
        and "/.build/" not in path.as_posix()
        and "/SourcePackages/" not in path.as_posix()
    )


def _web_files(root: Path) -> list[Path]:
    base = root / "src"
    if not base.exists():
        return []
    return sorted(
        path
        for path in base.rglob("*")
        if path.suffix in {".ts", ".tsx"}
        and ".test." not in path.name
        and "/__tests__/" not in path.as_posix()
    )


def count(root: Path = ROOT) -> dict[str, dict[str, int]]:
    """``{relative path: {category: n}}`` for every file with at least one literal."""
    found: dict[str, dict[str, int]] = {}
    for files, patterns in ((_swift_files(root), SWIFT_PATTERNS), (_web_files(root), WEB_PATTERNS)):
        for path in files:
            text = path.read_text(encoding="utf-8", errors="replace")
            counts = {name: len(pattern.findall(text)) for name, pattern in patterns.items()}
            counts = {name: n for name, n in counts.items() if n}
            if counts:
                found[path.relative_to(root).as_posix()] = counts
    return found


def failed(increases: list[str], decreases: list[str]) -> bool:
    """A rise or a stale-high baseline both fail. Equal counts pass."""
    return bool(increases or decreases)


def compare(current: dict[str, dict[str, int]], baseline: dict[str, dict[str, int]]) -> tuple[list[str], list[str]]:
    """``(increases, decreases)`` as readable lines."""
    increases, decreases = [], []
    for path in sorted(set(current) | set(baseline)):
        now, before = current.get(path, {}), baseline.get(path, {})
        for name in sorted(set(now) | set(before)):
            n, b = now.get(name, 0), before.get(name, 0)
            if n > b:
                increases.append(f"{path}: {n} {name} literal(s), baseline {b}")
            elif n < b:
                decreases.append(f"{path}: {n} {name} literal(s), baseline {b}")
    return increases, decreases


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--update", action="store_true", help="rewrite the baseline from the current tree")
    parser.add_argument("--allow-increase", action="store_true", help="with --update, accept higher counts")
    args = parser.parse_args(argv)

    current = count()
    baseline = json.loads(BASELINE.read_text(encoding="utf-8")) if BASELINE.exists() else {}
    increases, decreases = compare(current, baseline)

    if args.update:
        if increases and baseline and not args.allow_increase:
            print("Refusing to raise the baseline (pass --allow-increase to accept):", file=sys.stderr)
            for line in increases:
                print(f"  {line}", file=sys.stderr)
            return 1
        BASELINE.write_text(json.dumps(current, indent=1, sort_keys=True) + "\n", encoding="utf-8")
        total = sum(sum(c.values()) for c in current.values())
        print(f"Baseline written: {total} literal(s) in {len(current)} file(s).")
        return 0

    if failed(increases, decreases):
        if increases:
            print("Hardcoded design values went up. Use a token instead (see this script's docstring):", file=sys.stderr)
            for line in increases:
                print(f"  {line}", file=sys.stderr)
        if decreases:
            print("Baseline is above the tree. Run with --update to lock the lower count:", file=sys.stderr)
            for line in decreases:
                print(f"  {line}", file=sys.stderr)
        return 1
    total = sum(sum(c.values()) for c in current.values())
    print(f"design literals: baseline matches the tree ({total} remaining in {len(current)} file(s)).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
