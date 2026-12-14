"""Tests for scripts/check-design-literals.py (the design-literal ratchet)."""

from __future__ import annotations

import importlib.util
import tempfile
import unittest
from pathlib import Path

_SPEC = importlib.util.spec_from_file_location(
    "check_design_literals", Path(__file__).resolve().parent / "check-design-literals.py"
)
literals = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(literals)


def _tree(files: dict[str, str]) -> Path:
    root = Path(tempfile.mkdtemp())
    for rel, text in files.items():
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
    return root


class CountTests(unittest.TestCase):
    def test_counts_swift_and_web_literals_by_category(self):
        root = _tree({
            "ForgeSwift/App/Card.swift": (
                'let a = Color(hex: "FF4D00")\n'
                'let b = Color(red: 0.2, green: 0.1, blue: 0)\n'
                'Image(systemName: "x").font(.system(size: 14, weight: .bold))\n'
                'Image(systemName: "y").font(.system(size: FDS.Icon.sm))\n'
            ),
            "src/components/card.tsx": 'const c = "#FF4D00"; const d = "rgba(0,0,0,.1)"; <div className="p-[13px]" />',
        })
        found = literals.count(root)
        self.assertEqual(found["ForgeSwift/App/Card.swift"], {"hex": 1, "rgb": 1, "font": 1})
        self.assertEqual(found["src/components/card.tsx"], {"hex": 1, "rgb": 1, "px": 1})

    def test_token_definitions_and_tests_are_not_counted(self):
        root = _tree({
            "ForgeSwift/ForgeCore/Sources/ForgeCore/DesignSystem/ForgePalette.swift": 'Color(forgeHex: "FFE28A")',
            "ForgeSwift/ForgeSwiftTests/SplashTests.swift": 'Color(hex: "09090B")',
            "src/lib/design-tokens.test.ts": 'expect("#09090B")',
        })
        self.assertEqual(literals.count(root), {})


class CompareTests(unittest.TestCase):
    def test_compare_reports_increases_and_decreases_and_both_fail_the_gate(self):
        baseline = {"a.swift": {"hex": 2}, "b.tsx": {"px": 1}}
        current = {"a.swift": {"hex": 3}, "b.tsx": {}, "c.swift": {"font": 1}}
        increases, decreases = literals.compare(current, baseline)
        self.assertEqual(increases, [
            "a.swift: 3 hex literal(s), baseline 2",
            "c.swift: 1 font literal(s), baseline 0",
        ])
        self.assertEqual(decreases, ["b.tsx: 0 px literal(s), baseline 1"])
        self.assertTrue(literals.failed(increases, []))
        self.assertTrue(literals.failed([], decreases))
        self.assertFalse(literals.failed([], []))

    def test_the_committed_baseline_matches_the_tree(self):
        # CI runs the check itself; this keeps a stale baseline from hiding
        # an increase behind an earlier, larger count.
        current = literals.count()
        baseline = __import__("json").loads(literals.BASELINE.read_text(encoding="utf-8"))
        increases, decreases = literals.compare(current, baseline)
        self.assertEqual(increases, [])
        # A baseline left above the tree hides a later increase up to the old
        # count. Lock every decrease in the same change that removes it.
        self.assertEqual(decreases, [])


if __name__ == "__main__":
    unittest.main()
