#!/usr/bin/env python3
"""Fail when pnpm-lock.yaml cannot be installed with --frozen-lockfile.

Frontend CI has gone red on main more than once because Dependabot PRs that
each touch pnpm-lock.yaml merge into a file YAML forbids: the same
`postcss@8.5.33` mapping key copied six times in `packages:` and again in
`snapshots:` (#552 / #554 / #555, then #558). pnpm then dies at
`ERR_PNPM_BROKEN_LOCKFILE` before lint, typecheck, test, or build run.

After the duplicate keys are gone, the next failure is quieter:
`ERR_PNPM_OUTDATED_LOCKFILE` because a merge updated the lockfile's importer
specifier (`framer-motion: ^14.14.0`) without the matching package.json bump.

This is the same finding, on Linux, in about a second, with a message that
names the key and the line. It does not install anything and does not
regenerate the lockfile.

Exit 1 on any finding.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

CONFLICT = re.compile(r"^(<<<<<<< |=======\s*$|>>>>>>> )")
# Mapping key at the start of a YAML line. Quoted keys appear for names that
# start with @ (`'@tailwindcss/postcss@4.3.5':`).
MAPPING_KEY = re.compile(
    r"""^(\s*)(?:'([^']+)'|"([^"]+)"|([^:#\s][^:]*?))\s*:(?:\s|$|#)"""
)


def mapping_key(line: str) -> tuple[int, str] | None:
    if not line.strip() or line.lstrip().startswith("#"):
        return None
    if line.lstrip().startswith("- "):
        return None
    match = MAPPING_KEY.match(line.rstrip("\n"))
    if not match:
        return None
    indent = len(match.group(1).replace("\t", "  "))
    key = match.group(2) or match.group(3) or match.group(4)
    return indent, key.strip()


def duplicate_sibling_keys(text: str) -> list[str]:
    """Identical mapping keys under the same parent indent — YAML-illegal."""
    siblings: dict[int, dict[str, int]] = {}
    findings: list[str] = []
    for lineno, raw in enumerate(text.splitlines(), 1):
        parsed = mapping_key(raw)
        if parsed is None:
            continue
        indent, key = parsed
        for deeper in [i for i in siblings if i > indent]:
            del siblings[deeper]
        bucket = siblings.setdefault(indent, {})
        if key in bucket:
            findings.append(
                f"duplicate mapping key {key!r} at line {lineno} "
                f"(first defined at line {bucket[key]})"
            )
        else:
            bucket[key] = lineno
    return findings


def conflict_markers(text: str) -> list[str]:
    findings: list[str] = []
    for lineno, raw in enumerate(text.splitlines(), 1):
        if CONFLICT.match(raw):
            findings.append(f"merge conflict marker at line {lineno}: {raw.rstrip()!r}")
    return findings


def _unquote(value: str) -> str:
    value = value.strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
        return value[1:-1]
    return value


def parse_lockfile_overrides(text: str) -> dict[str, str]:
    overrides: dict[str, str] = {}
    in_overrides = False
    for raw in text.splitlines():
        if raw.startswith("overrides:"):
            in_overrides = True
            continue
        if in_overrides:
            if raw.strip() == "":
                continue
            if raw.startswith("importers:"):
                break
            parsed = mapping_key(raw)
            if parsed is None:
                continue
            indent, key = parsed
            if indent == 0:
                break
            _, _, rest = raw.partition(":")
            overrides[key] = _unquote(rest)
    return overrides


def parse_importer_specifiers(text: str) -> dict[str, dict[str, str]]:
    """Root importer (`.`) specifiers, keyed by dependencies / devDependencies."""
    sections: dict[str, dict[str, str]] = {
        "dependencies": {},
        "devDependencies": {},
    }
    in_importers = False
    in_root = False
    section: str | None = None
    current_name: str | None = None
    for raw in text.splitlines():
        if raw.startswith("importers:"):
            in_importers = True
            continue
        if not in_importers:
            continue
        if raw.startswith("packages:"):
            break
        if raw == "  .:":
            in_root = True
            continue
        if not in_root:
            continue
        # A sibling importer (not used today) would be indent-2 and not `.`.
        parsed = mapping_key(raw)
        if parsed is not None:
            indent, key = parsed
            if indent == 2 and key != ".":
                break
            if indent == 4 and key in sections:
                section = key
                current_name = None
                continue
            if indent == 6 and section is not None:
                current_name = key
                continue
            if indent == 8 and key == "specifier" and section and current_name:
                _, _, rest = raw.partition(":")
                sections[section][current_name] = _unquote(rest)
    return sections


def json_overrides(manifest: dict) -> dict[str, str]:
    pnpm = manifest.get("pnpm") or {}
    raw = pnpm.get("overrides") or {}
    return {str(k): str(v) for k, v in raw.items()}


def expected_importer_specifier(
    name: str, manifest_spec: str, overrides: dict[str, str]
) -> str:
    """pnpm writes the override value as the importer specifier when one applies."""
    if name in overrides:
        return overrides[name]
    return manifest_spec


def specifier_drift(
    manifest: dict, lock_sections: dict[str, dict[str, str]], overrides: dict[str, str]
) -> list[str]:
    findings: list[str] = []
    for section, field in (
        ("dependencies", "dependencies"),
        ("devDependencies", "devDependencies"),
    ):
        wanted = manifest.get(field) or {}
        locked = lock_sections.get(section) or {}
        for name, spec in wanted.items():
            expect = expected_importer_specifier(name, str(spec), overrides)
            if name not in locked:
                findings.append(
                    f"{section} {name!r} is in package.json ({spec}) but missing "
                    f"from the lockfile importer"
                )
                continue
            if locked[name] != expect:
                findings.append(
                    f"{section} {name!r}: lockfile specifier {locked[name]!r} "
                    f"does not match package.json {spec!r}"
                    + (f" (override {overrides[name]!r})" if name in overrides else "")
                )
        extra = sorted(set(locked) - set(wanted))
        for name in extra:
            findings.append(
                f"{section} {name!r} is in the lockfile importer but not in package.json"
            )
    return findings


def override_drift(manifest: dict, lock_overrides: dict[str, str]) -> list[str]:
    wanted = json_overrides(manifest)
    findings: list[str] = []
    for name, spec in wanted.items():
        if name not in lock_overrides:
            findings.append(
                f"pnpm.overrides {name!r} is in package.json ({spec}) but missing "
                f"from the lockfile overrides block"
            )
        elif lock_overrides[name] != spec:
            findings.append(
                f"pnpm.overrides {name!r}: lockfile {lock_overrides[name]!r} "
                f"does not match package.json {spec!r}"
            )
    for name in sorted(set(lock_overrides) - set(wanted)):
        findings.append(
            f"pnpm.overrides {name!r} is in the lockfile but not in package.json"
        )
    return findings


def check(package_json: Path, lockfile: Path) -> list[str]:
    findings: list[str] = []
    if not package_json.is_file():
        return [f"missing {package_json}"]
    if not lockfile.is_file():
        return [f"missing {lockfile}"]

    manifest = json.loads(package_json.read_text(encoding="utf-8"))
    lock_text = lockfile.read_text(encoding="utf-8")

    findings += conflict_markers(lock_text)
    findings += duplicate_sibling_keys(lock_text)
    lock_overrides = parse_lockfile_overrides(lock_text)
    findings += override_drift(manifest, lock_overrides)
    findings += specifier_drift(
        manifest, parse_importer_specifiers(lock_text), json_overrides(manifest)
    )
    return findings


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--package-json",
        type=Path,
        default=ROOT / "package.json",
        help="path to package.json (default: repo root)",
    )
    parser.add_argument(
        "--lockfile",
        type=Path,
        default=ROOT / "pnpm-lock.yaml",
        help="path to pnpm-lock.yaml (default: repo root)",
    )
    args = parser.parse_args(argv)

    findings = check(args.package_json, args.lockfile)
    if findings:
        print("pnpm-lock.yaml would fail `pnpm install --frozen-lockfile`:\n")
        for finding in findings:
            print(f"  {finding}")
        print(f"\n{len(findings)} problem(s). Duplicate keys come from merging")
        print("Dependabot branches that both edited pnpm-lock.yaml — keep one copy")
        print("of the identical block. Specifier drift is the same merge leaving")
        print("the lockfile importer ahead of package.json; hand-align the")
        print("specifier string and do not regenerate unless you intend to change")
        print("resolved versions.")
        return 1

    print("check-pnpm-lockfile: lockfile has no duplicate keys and matches package.json")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
