#!/usr/bin/env python3
"""Text in the phone app scales with Dynamic Type.

`ForgeFont.sans(N)` / `ForgeFont.serif(N)` without `relativeTo:` is
`Font.custom(_:fixedSize:)`, which ignores the user's text size. Use a named
`ForgeType` role, a text-style overload (`ForgeFont.sans(.caption)`), or pass
`relativeTo:` (same size at the default setting, scales from there). The
legacy helpers `ForgeType.title(28)` / `FDS.TypeScale.body(15)` are the same
trap and have no call sites; keep it that way.

Two fixed sizes are deliberate. Each is listed with the reason, and a test
checks the reason still holds.
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "ForgeSwift" / "ForgeSwift"

# A ForgeFont call whose first argument is a number, nested parens allowed.
FIXED = re.compile(r"ForgeFont\.(?:sans|serif)\(\s*\d[\d.]*(?:[^()]|\([^()]*\))*\)")
LEGACY = re.compile(
    r"\b(?:ForgeType\.(?:title|body|caption|metric|serif)"
    r"|(?:FDS\.)?TypeScale\.(?:pageTitle|display|title|body|label|micro))\("
)
# The legacy helpers are defined here (they forward to ForgeType's).
LEGACY_DEFINITIONS = {"ForgeDesignSystem.swift"}

ALLOWED = {
    ("ActiveWorkoutView.swift", "ForgeFont.sans(58, weight: .bold)"):
        "in-session hero numeral: one line, shrinks before it wraps",
    ("ContentView.swift", "ForgeFont.sans(10, weight: .semibold)"):
        "tab bar label: the Large Content Viewer shows it at large text sizes",
}


def _swift_files():
    return sorted(APP.rglob("*.swift"))


class DynamicTypeFontTests(unittest.TestCase):
    def test_app_text_has_no_new_fixed_size_forge_font(self):
        offenders, seen = [], set()
        for path in _swift_files():
            rel = path.relative_to(APP).as_posix()
            for n, line in enumerate(path.read_text(encoding="utf-8").split("\n"), 1):
                for match in FIXED.finditer(line):
                    call = match.group(0)
                    if "relativeTo" in call:
                        continue
                    if (path.name, call) in ALLOWED:
                        seen.add((path.name, call))
                        continue
                    offenders.append(f"{rel}:{n}: {call}")
        self.assertEqual(
            offenders, [],
            "Fixed-size text ignores Dynamic Type. Add `relativeTo:` with the "
            "matching text style (11 .caption2, 12 .caption, 13 .footnote, "
            "15 .subheadline, 17 .body) or use a ForgeType role.",
        )
        # A stale exception would silently allow the next fixed font.
        self.assertEqual(seen, set(ALLOWED), "an ALLOWED entry no longer matches its line")

    def test_legacy_fixed_type_helpers_have_no_call_sites(self):
        uses = []
        for path in _swift_files():
            if path.name in LEGACY_DEFINITIONS:
                continue
            for n, line in enumerate(path.read_text(encoding="utf-8").split("\n"), 1):
                if LEGACY.search(line):
                    uses.append(f"{path.relative_to(APP).as_posix()}:{n}: {line.strip()}")
        self.assertEqual(uses, [], "legacy fixed-size helpers ignore Dynamic Type; use a ForgeType role")

    def test_each_exception_still_holds(self):
        workout = (APP / "ActiveWorkoutView.swift").read_text(encoding="utf-8")
        numeral = workout.split("private func heroNumeral", 1)[1].split("\n    }", 1)[0]
        self.assertIn(".lineLimit(1)", numeral)
        self.assertIn(".minimumScaleFactor(", numeral)

        shell = (APP / "ContentView.swift").read_text(encoding="utf-8")
        tabs = shell.count(".font(ShellTabStyle.labelFont)")
        self.assertGreater(tabs, 0)
        self.assertEqual(shell.count(".accessibilityShowsLargeContentViewer {"), tabs,
                         "every tab using the fixed label font needs the Large Content Viewer")


if __name__ == "__main__":
    unittest.main()
