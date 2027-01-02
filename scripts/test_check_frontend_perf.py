#!/usr/bin/env python3
"""The frontend performance gate fails on the regressions it claims to catch."""

from __future__ import annotations

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts" / "check-frontend-perf.py"


class FrontendPerfGateTests(unittest.TestCase):
    def test_current_tree_passes(self):
        import subprocess

        result = subprocess.run(
            ["python3", str(SCRIPT)],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("OK", result.stdout)

    def test_script_names_the_locked_pages(self):
        text = SCRIPT.read_text(encoding="utf-8")
        for needle in (
            "runPositions(in:",
            "ForgeScreenStack(lazy: true)",
            "ENABLE_PREVIEWS = YES",
            "ProgressPageView.swift",
            "MenstrualHealthView.swift",
            "SleepSoundsTab.swift",
            "SleepAlarmTab.swift",
            "eager VStack",
            "partner pane must stay flattened",
            "scrollTo(edge: .bottom)",
            "LifestyleView.swift",
            "ProgressStatsView.swift",
            "HydrationView.swift",
            "forgeTruncatedInt",
        ):
            self.assertIn(needle, text)


if __name__ == "__main__":
    unittest.main()
