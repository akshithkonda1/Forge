#!/usr/bin/env python3
"""Locks that CI edits cannot drop a required check or loosen a safety gate.

The numbers are the loosest values main already ships. A tighter number
still passes. A higher launch limit, a Terraform apply on push, or a
required check that no longer runs on pull_request fails.

Branch protection ruleset 26415381 on main requires these check names.
They are not read from the API here, because this test has to fail in
CI before a workflow change can merge.
"""

from __future__ import annotations

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WORKFLOWS = ROOT / ".github" / "workflows"
THRESHOLDS = ROOT / "ForgeSwift" / "Scripts" / "launch-gate" / "thresholds.env"

# Ruleset 26415381 required contexts, and the workflow whose job name
# produces that context. health-leak / health-leak is the reusable
# workflow, called from each of these.
REQUIRED_JOBS = {
    "backend-ci.yml": ("backend-test",),
    "simrunner.yml": ("simrunner-unit",),
    "swift.yml": ("swift-build",),
    "terraform.yml": ("Terraform Checks",),
    "repo-hygiene.yml": (
        "No file-sync conflict copies",
        "Xcode project structure",
        "Partner redaction boundary",
        "Life Context privacy boundary",
    ),
}

# Loosest value still allowed. Direction is which way is a weaker gate.
# "max" fails when the file's number is greater than this.
# "min" fails when the file's number is smaller than this.
LAUNCH_LIMITS = {
    "FIRST_FRAME_MAX_S": ("max", 8.0),
    "BLANK_DOMINANT_SHARE": ("max", 0.995),
    "FRAME_DIFF_MIN_SHARE": ("min", 0.10),
    "FIRST_FRAME_CONSECUTIVE": ("min", 2.0),
    "MAIN_THREAD_BLOCK_MAX_S": ("max", 3.0),
    "MEMORY_STEADY_AT_S": ("min", 30.0),
    "MEMORY_MAX_MB": ("max", 450.0),
    "MEMORY_GROWTH_MAX_MB": ("max", 80.0),
    # A shorter CPU window is a weaker sample. A higher ceiling is looser.
    "CPU_WINDOW_S": ("min", 10.0),
    "CPU_STEADY_MAX_PCT": ("max", 50.0),
    "DATA_MAX_MB": ("max", 20.0),
    "BUNDLE_MAX_MB": ("max", 250.0),
    "PREP_WATCHDOG_S": ("max", 60.0),
    # Fresh install must still be in the interview this long. Lower is looser:
    # the app's own prep watchdog is 60s, and main holds until 75s.
    "FRESH_INSTALL_HOLD_S": ("min", 75.0),
}

HEALTH_LEAK_ENV = {
    "FORGE_HEALTH_LEAK_DESTROY": "0",
    "FORGE_HEALTH_LEAK_QUARANTINE": "0",
    "FORGE_HEALTH_LEAK_APPLY": "0",
    "FORGE_HEALTH_LEAK_AUTO_BLOCK": "0",
    "ARIA_BEDROCK_ENABLED": "false",
}

# audit-level / fail-on-severity. Earlier in the tuple is stricter.
SEVERITY_RANK = ("low", "moderate", "medium", "high", "critical")


def _read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def _code(text: str) -> str:
    """Drop full-line comments so a policy comment can name a forbidden key."""
    kept = []
    for line in text.splitlines():
        if line.lstrip().startswith("#"):
            continue
        kept.append(line)
    return "\n".join(kept)


def _top_blocks(text: str) -> dict[str, list[str]]:
    blocks: dict[str, list[str]] = {}
    current: str | None = None
    for line in text.splitlines():
        if line and not line[0].isspace() and not line.startswith("#"):
            current = line.split(":", 1)[0]
            blocks[current] = [line]
        elif current is not None:
            blocks[current].append(line)
    return blocks


def _events(on_lines: list[str]) -> dict[str, list[str]]:
    events: dict[str, list[str]] = {}
    current: str | None = None
    for line in on_lines[1:]:
        if line.startswith("  ") and not line.startswith("   ") and line.rstrip().endswith(":"):
            current = line.strip()[:-1]
            events[current] = []
        elif current is not None:
            events[current].append(line)
    return events


def _checkout_steps(text: str) -> list[str]:
    lines = text.splitlines()
    steps: list[str] = []
    for index, line in enumerate(lines):
        stripped = line.lstrip()
        if stripped.startswith("#") or "uses: actions/checkout@" not in line:
            continue
        base = len(line) - len(stripped)
        body = [line]
        for follow in lines[index + 1 :]:
            if not follow.strip():
                body.append(follow)
                continue
            indent = len(follow) - len(follow.lstrip())
            if indent < base or (indent == base and follow.lstrip().startswith("- ")):
                break
            body.append(follow)
        steps.append("\n".join(body))
    return steps


def _quoted_name(line: str) -> str:
    value = line.split(":", 1)[1].strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in {"'", '"'}:
        value = value[1:-1]
    return value


class WorkflowGateTests(unittest.TestCase):
    def test_required_checks_still_run_on_pull_request_and_merge_group(self):
        for filename, jobs in REQUIRED_JOBS.items():
            text = _read(WORKFLOWS / filename)
            events = _events(_top_blocks(text)["on"])
            self.assertIn("pull_request", events, filename)
            self.assertIn("merge_group", events, filename)
            body = "\n".join(events["pull_request"])
            self.assertNotIn("paths:", body, filename)
            for job in jobs:
                self.assertTrue(
                    any(_quoted_name(line) == job for line in text.splitlines() if "name:" in line),
                    f"{filename} no longer has job {job}",
                )
            self.assertIn("uses: ./.github/workflows/health-leak-gate.yml", text, filename)

    def test_security_workflow_stays_on_every_pull_request(self):
        text = _read(WORKFLOWS / "security.yml")
        events = _events(_top_blocks(text)["on"])
        self.assertIn("pull_request", events)
        self.assertIn("merge_group", events)
        self.assertNotIn("paths:", "\n".join(events["pull_request"]))
        self.assertNotIn("pull_request_target", text)
        # security-and-quality is a superset of security-extended (main moved to it).
        self.assertTrue(
            "queries: security-extended" in text or "queries: security-and-quality" in text,
            "CodeQL query suite is weaker than security-extended",
        )
        self.assertIn("contents: read", text)
        self.assertNotIn("contents: write", text)

    def test_security_severity_bars_are_not_looser_than_high(self):
        text = _read(WORKFLOWS / "security.yml")
        self.assertIn("fail-on-severity:", text)
        severity = ""
        for line in text.splitlines():
            if "fail-on-severity:" in line:
                severity = line.split(":", 1)[1].strip()
        self.assertIn(severity, SEVERITY_RANK)
        self.assertLessEqual(SEVERITY_RANK.index(severity), SEVERITY_RANK.index("high"))
        # The Node audit only applies while the repo has a Node project; main
        # removed the web client and its pnpm audit job with it.
        if (ROOT / "pnpm-lock.yaml").exists():
            self.assertTrue(
                any(flag in text for flag in ("--audit-level=low", "--audit-level=moderate", "--audit-level=high")),
                text,
            )
        self.assertNotIn("--audit-level=critical", text)
        self.assertIn("bandit", text)
        self.assertTrue("-lll" in text or "-ll" in text, text)

    def test_checkout_credentials_do_not_persist_except_the_model_ids_push(self):
        true_files = []
        for path in sorted(WORKFLOWS.glob("*.yml")):
            for step in _checkout_steps(_read(path)):
                self.assertIn(
                    "persist-credentials:",
                    step,
                    f"{path.name} checkout has no persist-credentials:\n{step}",
                )
                if "persist-credentials: true" in step:
                    true_files.append(path.name)
                    self.assertNotIn("persist-credentials: false", step)
        self.assertEqual(true_files, ["model-ids.yml"])
        model_ids = _read(WORKFLOWS / "model-ids.yml")
        self.assertNotIn("upload-artifact", model_ids)
        self.assertEqual(model_ids.count("persist-credentials: true"), 1)

    def test_terraform_apply_is_dispatch_only_and_not_cancellable(self):
        text = _read(WORKFLOWS / "terraform.yml")
        # Job keys sit at two-space indent. The apply job runs to the next
        # one, or to the end of the file when it is last.
        lines = text.split("  terraform-apply:", 1)[1].splitlines()
        job_lines = []
        for line in lines[1:]:
            if line.startswith("  ") and not line.startswith("   ") and line.rstrip().endswith(":"):
                break
            job_lines.append(line)
        job = "\n".join(job_lines)
        self.assertIn(
            "if: github.event_name == 'workflow_dispatch' && inputs.run_apply == true",
            job,
        )
        self.assertNotIn("github.event_name == 'push'", job)
        self.assertIn("cancel-in-progress: false", text)
        self.assertIn("cancel-in-progress: false", job)

    def test_launch_thresholds_are_not_looser_than_main(self):
        values: dict[str, float] = {}
        for raw in _read(THRESHOLDS).splitlines():
            line = raw.split("#", 1)[0].strip()
            if not line or "=" not in line:
                continue
            key, value = line.split("=", 1)
            values[key.strip()] = float(value.strip())
        for key, (direction, limit) in LAUNCH_LIMITS.items():
            self.assertIn(key, values)
            if direction == "max":
                self.assertLessEqual(values[key], limit, key)
            else:
                self.assertGreaterEqual(values[key], limit, key)
        workflow = _read(WORKFLOWS / "launch-stability.yml")
        events = _events(_top_blocks(workflow)["on"])
        for event in ("pull_request", "push"):
            body = "\n".join(events[event])
            self.assertIn("**/thresholds.env", body)
            self.assertIn("**/launch_gate.py", body)
        self.assertIn("launch_gate.py", workflow)
        self.assertNotIn("continue-on-error:", _code(workflow))
        self.assertIn("cancel-in-progress: ${{ github.event_name == 'pull_request' }}", workflow)

    def test_health_leak_gate_stays_fail_closed(self):
        text = _read(WORKFLOWS / "health-leak-gate.yml")
        for key, value in HEALTH_LEAK_ENV.items():
            self.assertIn(f'{key}: "{value}"', text)
        self.assertNotIn("continue-on-error:", _code(text))


if __name__ == "__main__":
    unittest.main()
