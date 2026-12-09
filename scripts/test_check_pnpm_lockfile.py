#!/usr/bin/env python3
"""Lockfile hygiene gate — the #558 class of Frontend CI reds."""

from __future__ import annotations

import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts" / "check-pnpm-lockfile.py"


def _load():
    spec = importlib.util.spec_from_file_location("check_pnpm_lockfile", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(module)
    return module


mod = _load()

POSTCSS_BLOCK = """\
  postcss@8.5.33:
    resolution: {integrity: sha512-RVHEU9/Pp1Fnjr/MpAJsZoADukCKhfIi15OunEYiGktIkYLkPVvC1sioWolGDS7XByMTx9m/IGbro0Js13zhnQ==}
    engines: {node: ^10 || ^12 || >=14}
"""

POSTCSS_SNAPSHOT = """\
  postcss@8.5.33:
    dependencies:
      nanoid: 3.3.20
      picocolors: 1.1.1
      source-map-js: 1.2.2
"""


def _manifest(**kwargs) -> dict:
    data = {
        "dependencies": {"framer-motion": "^14.12.0"},
        "devDependencies": {"playwright": "^1.65.0", "postcss": "^8.5.33"},
        "pnpm": {
            "overrides": {
                "postcss": "^8.5.10",
                "react": "19.3.0",
                "react-dom": "19.3.0",
            }
        },
    }
    data.update(kwargs)
    return data


def _lockfile(
    *,
    framer_spec: str = "^14.12.0",
    playwright_spec: str = "^1.65.0",
    postcss_spec: str = "^8.5.10",
    packages: str | None = None,
    snapshots: str | None = None,
    extra_importer: str = "",
    overrides: str | None = None,
) -> str:
    if packages is None:
        packages = POSTCSS_BLOCK
    if snapshots is None:
        snapshots = POSTCSS_SNAPSHOT
    if overrides is None:
        overrides = (
            "  postcss: ^8.5.10\n"
            "  react: 19.3.0\n"
            "  react-dom: 19.3.0\n"
        )
    return f"""\
lockfileVersion: '9.0'

settings:
  autoInstallPeers: true
  excludeLinksFromLockfile: false

overrides:
{overrides}
importers:

  .:
    dependencies:
      framer-motion:
        specifier: {framer_spec}
        version: 14.14.0
{extra_importer}    devDependencies:
      playwright:
        specifier: {playwright_spec}
        version: 1.65.1
      postcss:
        specifier: {postcss_spec}
        version: 8.5.33

packages:

{packages}
snapshots:

{snapshots}
"""


class DuplicateKeyTests(unittest.TestCase):
    def test_identical_postcss_blocks_are_findings(self):
        text = POSTCSS_BLOCK + "\n" + POSTCSS_BLOCK
        findings = mod.duplicate_sibling_keys(text)
        self.assertEqual(len(findings), 1, findings)
        self.assertIn("postcss@8.5.33", findings[0])
        self.assertIn("line 5", findings[0])
        self.assertIn("line 1", findings[0])

    def test_six_copies_like_main_at_ea689bcf(self):
        text = "".join(POSTCSS_BLOCK + "\n" for _ in range(6))
        findings = mod.duplicate_sibling_keys(text)
        self.assertEqual(len(findings), 5, findings)

    def test_packages_and_snapshots_each_flag_their_own_dupes(self):
        text = _lockfile(
            packages=POSTCSS_BLOCK + "\n" + POSTCSS_BLOCK,
            snapshots=POSTCSS_SNAPSHOT + "\n" + POSTCSS_SNAPSHOT,
        )
        findings = mod.duplicate_sibling_keys(text)
        self.assertEqual(len(findings), 2, findings)

    def test_resolution_keys_under_different_packages_are_not_dupes(self):
        text = """\
  picocolors@1.1.1:
    resolution: {integrity: sha512-aaaa}
  postcss@8.5.33:
    resolution: {integrity: sha512-bbbb}
"""
        self.assertEqual(mod.duplicate_sibling_keys(text), [])


class SpecifierTests(unittest.TestCase):
    def test_override_rewrites_importer_specifier(self):
        self.assertEqual(
            mod.expected_importer_specifier(
                "postcss", "^8.5.33", {"postcss": "^8.5.10"}
            ),
            "^8.5.10",
        )

    def test_mismatch_is_a_finding(self):
        findings = mod.specifier_drift(
            _manifest(),
            {
                "dependencies": {"framer-motion": "^14.14.0"},
                "devDependencies": {
                    "playwright": "^1.65.1",
                    "postcss": "^8.5.10",
                },
            },
            {"postcss": "^8.5.10", "react": "19.3.0", "react-dom": "19.3.0"},
        )
        names = " ".join(findings)
        self.assertIn("framer-motion", names)
        self.assertIn("playwright", names)
        self.assertNotIn("postcss", names)

    def test_matching_tree_is_clean(self):
        findings = mod.specifier_drift(
            _manifest(),
            {
                "dependencies": {"framer-motion": "^14.12.0"},
                "devDependencies": {
                    "playwright": "^1.65.0",
                    "postcss": "^8.5.10",
                },
            },
            {"postcss": "^8.5.10", "react": "19.3.0", "react-dom": "19.3.0"},
        )
        self.assertEqual(findings, [])


class EndToEndTests(unittest.TestCase):
    def _write(self, directory: Path, manifest: dict, lock: str) -> tuple[Path, Path]:
        package_json = directory / "package.json"
        lockfile = directory / "pnpm-lock.yaml"
        package_json.write_text(json.dumps(manifest), encoding="utf-8")
        lockfile.write_text(lock, encoding="utf-8")
        return package_json, lockfile

    def test_healthy_fixture_passes(self):
        with tempfile.TemporaryDirectory() as tmp:
            package_json, lockfile = self._write(
                Path(tmp), _manifest(), _lockfile()
            )
            self.assertEqual(mod.check(package_json, lockfile), [])

    def test_duplicate_postcss_fails_check(self):
        with tempfile.TemporaryDirectory() as tmp:
            lock = _lockfile(
                packages=POSTCSS_BLOCK + "\n" + POSTCSS_BLOCK,
            )
            package_json, lockfile = self._write(Path(tmp), _manifest(), lock)
            findings = mod.check(package_json, lockfile)
            self.assertTrue(any("postcss@8.5.33" in f for f in findings), findings)

    def test_specifier_drift_fails_check(self):
        with tempfile.TemporaryDirectory() as tmp:
            lock = _lockfile(framer_spec="^14.14.0", playwright_spec="^1.65.1")
            package_json, lockfile = self._write(Path(tmp), _manifest(), lock)
            findings = mod.check(package_json, lockfile)
            self.assertTrue(any("framer-motion" in f for f in findings), findings)
            self.assertTrue(any("playwright" in f for f in findings), findings)

    def test_conflict_marker_fails_check(self):
        with tempfile.TemporaryDirectory() as tmp:
            lock = _lockfile() + "<<<<<<< HEAD\n"
            package_json, lockfile = self._write(Path(tmp), _manifest(), lock)
            findings = mod.check(package_json, lockfile)
            self.assertTrue(any("conflict marker" in f for f in findings), findings)

    def test_override_block_drift_fails_check(self):
        with tempfile.TemporaryDirectory() as tmp:
            lock = _lockfile(overrides="  postcss: ^8.5.10\n  react: 19.3.0\n")
            package_json, lockfile = self._write(Path(tmp), _manifest(), lock)
            findings = mod.check(package_json, lockfile)
            self.assertTrue(any("react-dom" in f for f in findings), findings)

    def test_committed_lockfile_is_clean(self):
        findings = mod.check(ROOT / "package.json", ROOT / "pnpm-lock.yaml")
        self.assertEqual(findings, [], findings)

    def test_main_returns_zero_on_the_repo(self):
        self.assertEqual(mod.main([]), 0)


if __name__ == "__main__":
    unittest.main()
