"""The operator tools in backend/tools, exercised without AWS."""

from __future__ import annotations

import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import types
import unittest
from unittest import mock
from pathlib import Path

import _bootstrap

_bootstrap.load()

TOOLS = Path(__file__).resolve().parents[1] / "tools"


def _load(name: str):
    spec = importlib.util.spec_from_file_location(f"forge_tool_{name}", TOOLS / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


deploy_lambda = _load("deploy_lambda")
build_package = _load("build_lambda_package")
lambda_report = _load("lambda_report")


class _FakeLambda:
    def __init__(self, alias_version="41", versions=("$LATEST", "40", "41", "42")):
        self.alias_version = alias_version
        self.versions = list(versions)
        self.updated = None

    def get_alias(self, *, FunctionName, Name):
        return {"FunctionVersion": self.alias_version}

    def list_versions_by_function(self, *, FunctionName, Marker=None):
        half = len(self.versions) // 2
        if Marker is None:
            return {"Versions": [{"Version": v} for v in self.versions[:half]], "NextMarker": "more"}
        return {"Versions": [{"Version": v} for v in self.versions[half:]]}

    def update_alias(self, **kwargs):
        self.updated = kwargs


class _FakeCodeDeploy:
    def __init__(self, statuses):
        self.statuses = list(statuses)
        self.created = None

    def create_deployment(self, **kwargs):
        self.created = kwargs
        return {"deploymentId": "d-1"}

    def get_deployment(self, *, deploymentId):
        status = self.statuses.pop(0) if len(self.statuses) > 1 else self.statuses[0]
        info = {"status": status}
        if status == "Stopped":
            info["rollbackInfo"] = {"rollbackMessage": "Alarm forge-dev-lambda-errors fired"}
        return {"deploymentInfo": info}


class DeployToolTests(unittest.TestCase):
    def test_appspec_names_the_alias_and_both_versions(self):
        spec = json.loads(deploy_lambda.build_appspec("forge-dev-api", "live", "41", "42"))
        properties = spec["Resources"][0]["ForgeApi"]["Properties"]
        self.assertEqual(spec["Resources"][0]["ForgeApi"]["Type"], "AWS::Lambda::Function")
        self.assertEqual(
            properties, {"Name": "forge-dev-api", "Alias": "live", "CurrentVersion": "41", "TargetVersion": "42"}
        )

    def test_rollout_targets_the_newest_published_version_never_latest(self):
        self.assertEqual(deploy_lambda.plan_rollout(_FakeLambda(), "fn", "live", None), ("41", "42"))
        self.assertEqual(deploy_lambda.plan_rollout(_FakeLambda(), "fn", "live", "40"), ("41", "40"))
        with self.assertRaises(SystemExit):
            deploy_lambda.plan_rollout(_FakeLambda(), "fn", "live", "$LATEST")
        with self.assertRaises(SystemExit):
            deploy_lambda.latest_published_version(_FakeLambda(versions=("$LATEST",)), "fn")

    def test_wait_reports_success_and_alarm_rollback(self):
        lines: list[str] = []
        ok = _FakeCodeDeploy(["Created", "InProgress", "Succeeded"])
        self.assertEqual(
            deploy_lambda.wait_for_rollout(ok, "d-1", sleep=lambda _s: None, log=lines.append), "Succeeded"
        )
        stopped = _FakeCodeDeploy(["InProgress", "Stopped"])
        self.assertEqual(
            deploy_lambda.wait_for_rollout(stopped, "d-1", sleep=lambda _s: None, log=lines.append), "Stopped"
        )
        self.assertTrue(any("Alarm forge-dev-lambda-errors fired" in line for line in lines))

    def test_wait_gives_up_after_its_timeout(self):
        stuck = _FakeCodeDeploy(["InProgress"])
        status = deploy_lambda.wait_for_rollout(
            stuck, "d-1", poll_seconds=10, timeout_seconds=30, sleep=lambda _s: None, log=lambda _m: None
        )
        self.assertEqual(status, "TimedOut")

    def test_rollback_moves_all_traffic_and_dry_run_moves_none(self):
        client = _FakeLambda()
        deploy_lambda.roll_back(client, "fn", "live", "40", dry_run=True, log=lambda _m: None)
        self.assertIsNone(client.updated)
        deploy_lambda.roll_back(client, "fn", "live", "40", dry_run=False, log=lambda _m: None)
        self.assertEqual(client.updated["FunctionVersion"], "40")
        self.assertEqual(client.updated["RoutingConfig"], {"AdditionalVersionWeights": {}})
        with self.assertRaises(SystemExit):
            deploy_lambda.roll_back(client, "fn", "live", "$LATEST", dry_run=False)

    def test_start_rollout_sends_an_inline_appspec(self):
        codedeploy = _FakeCodeDeploy(["Succeeded"])
        deploy_lambda.start_rollout(codedeploy, app="a", group="g", appspec="{}", description="x" * 300)
        self.assertEqual(codedeploy.created["revision"]["revisionType"], "AppSpecContent")
        self.assertLessEqual(len(codedeploy.created["description"]), 100)

    def test_terraform_outputs_are_read_by_name_only(self):
        calls = []

        def fake_run(cmd, **kwargs):
            calls.append(cmd)
            name = cmd[-1]
            if name == "codedeploy_app_name":
                return subprocess.CompletedProcess(cmd, 0, stdout='""', stderr="")
            if name == "codedeploy_deployment_group_name":
                return subprocess.CompletedProcess(cmd, 1, stdout="", stderr="Output not found")
            return subprocess.CompletedProcess(cmd, 0, stdout=json.dumps(f"value-of-{name}"), stderr="")

        with mock.patch.object(deploy_lambda.subprocess, "run", side_effect=fake_run):
            outputs = deploy_lambda.terraform_outputs("backend/infra")
        # Every call names one output; a bare `terraform output -json` would
        # print the identity-provider secrets in state.
        self.assertEqual([cmd[-1] for cmd in calls], list(deploy_lambda.TERRAFORM_OUTPUTS))
        for cmd in calls:
            self.assertEqual(cmd[:4], ["terraform", "-chdir=backend/infra", "output", "-json"])
            self.assertEqual(len(cmd), 5)
        self.assertEqual(outputs["backend_lambda_name"], "value-of-backend_lambda_name")
        self.assertIsNone(outputs["codedeploy_app_name"])
        self.assertIsNone(outputs["codedeploy_deployment_group_name"])

    def test_ci_skip_flag_is_a_no_op_while_staged_deploys_are_off(self):
        outputs = {name: None for name in deploy_lambda.TERRAFORM_OUTPUTS}
        outputs["backend_lambda_name"] = "forge-dev-api"
        fake_boto3 = types.SimpleNamespace(session=types.SimpleNamespace(
            Session=lambda **_: types.SimpleNamespace(client=lambda *_a, **_k: object())
        ))
        with mock.patch.object(deploy_lambda, "terraform_outputs", return_value=outputs), \
                mock.patch.dict(sys.modules, {"boto3": fake_boto3}):
            self.assertEqual(deploy_lambda.main(["--from-terraform", "x", "--skip-if-unstaged"]), 0)
            with self.assertRaises(SystemExit):
                deploy_lambda.main(["--from-terraform", "x"])

    def test_env_names_treat_none_as_unset_and_skip_when_unstaged(self):
        env = {
            "FORGE_LAMBDA_NAME": "forge-dev-api",
            "FORGE_LAMBDA_ALIAS": "live",
            "FORGE_LAMBDA_VERSION": "42",
            "FORGE_CODEDEPLOY_APP": "none",
            "FORGE_CODEDEPLOY_GROUP": "  NULL ",
        }
        self.assertIsNone(deploy_lambda._present("none"))
        self.assertIsNone(deploy_lambda._present(" NULL "))
        with mock.patch.dict(os.environ, env, clear=False):
            outputs = deploy_lambda.outputs_from_env()
        self.assertEqual(outputs["backend_lambda_name"], "forge-dev-api")
        self.assertEqual(outputs["backend_lambda_published_version"], "42")
        self.assertIsNone(outputs["codedeploy_app_name"])
        self.assertIsNone(outputs["codedeploy_deployment_group_name"])
        fake_boto3 = types.SimpleNamespace(session=types.SimpleNamespace(
            Session=lambda **_: types.SimpleNamespace(client=lambda *_a, **_k: object())
        ))
        with mock.patch.dict(os.environ, env, clear=False), mock.patch.dict(sys.modules, {"boto3": fake_boto3}):
            self.assertEqual(deploy_lambda.main(["--from-env", "--skip-if-unstaged"]), 0)
            with self.assertRaises(SystemExit):
                deploy_lambda.main(["--from-env"])


class RolloutBoundaryTests(unittest.TestCase):
    """The rollout workflow must not inherit the apply role or read state."""

    ROOT = Path(__file__).resolve().parents[2]

    def test_workflow_uses_only_the_rollout_role(self):
        text = (self.ROOT / ".github" / "workflows" / "lambda-rollout.yml").read_text(encoding="utf-8")
        for forbidden in (
            "AWS_ACCESS_KEY_ID",
            "AWS_SECRET_ACCESS_KEY",
            "AWS_SESSION_TOKEN",
            "secrets.AWS_ROLE_ARN",
            "terraform init",
            "terraform output",
        ):
            self.assertNotIn(forbidden, text, forbidden)
        self.assertIn("secrets.AWS_ROLLOUT_ROLE_ARN", text)
        self.assertIn("--from-env", text)
        self.assertIn("github.ref == 'refs/heads/main'", text)
        # id-token stays on the job. The workflow-level token stays read-only.
        workflow_permissions = text.split("jobs:", 1)[0]
        self.assertNotIn("id-token:", workflow_permissions)
        self.assertIn("id-token: write", text.split("jobs:", 1)[1])

    def test_rollout_role_cannot_read_state_or_apply_the_stack(self):
        text = (self.ROOT / "backend" / "infra" / "bootstrap" / "rollout_oidc.tf").read_text(encoding="utf-8")
        for forbidden in (
            "StringLike",
            "s3:",
            "dynamodb:",
            "cognito-idp:",
            "lambda:*",
            'resources = ["*"]',
            "var.github_oidc_allowed_subs",
            "aws_s3_bucket.tf_state",
        ):
            self.assertNotIn(forbidden, text, forbidden)
        self.assertIn("lambda-rollout.yml@refs/heads/main", text)
        self.assertIn("ssm:GetParameter", text)
        self.assertIn("iam:PassRole", text)
        self.assertIn("codedeploy.amazonaws.com", text)
        self.assertIn('actions = ["sts:AssumeRoleWithWebIdentity"]', text)

    def test_new_deploy_flags_stay_off_by_default(self):
        text = (self.ROOT / "backend" / "infra" / "variables.tf").read_text(encoding="utf-8")
        for name in ("enable_staged_deploys", "split_aria_lambda", "enable_chat_streaming"):
            chunk = text.split(f'variable "{name}"', 1)[1].split("\nvariable ", 1)[0]
            self.assertIn("default     = false", chunk, name)


class BuildPackageTests(unittest.TestCase):
    def _source(self, root: Path) -> Path:
        source = root / "src"
        (source / "pkg").mkdir(parents=True)
        (source / "handler.py").write_text("VALUE = 41 + 1\n", encoding="utf-8")
        (source / "pkg" / "__init__.py").write_text("", encoding="utf-8")
        (source / "pkg" / "mod.py").write_text("def f():\n    return 'ok'\n", encoding="utf-8")
        (source / "run.sh").write_text("#!/bin/sh\n", encoding="utf-8")
        (source / "__pycache__").mkdir()
        (source / "__pycache__" / "stale.cpython-39.pyc").write_bytes(b"stale")
        return source

    def test_refuses_an_interpreter_that_is_not_the_lambda_runtime(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = self._source(Path(tmp))
            other = (sys.version_info[0], sys.version_info[1] + 1)
            with self.assertRaises(SystemExit):
                build_package.build(Path(tmp) / "out", source=source, runtime=other)
            self.assertFalse((Path(tmp) / "out").exists())

    def test_package_has_bytecode_for_every_module_and_no_stale_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = self._source(Path(tmp))
            out = Path(tmp) / "out"
            count = build_package.build(out, source=source, runtime=sys.version_info[:2])
            self.assertEqual(count, 3)
            self.assertTrue((out / "run.sh").exists())
            self.assertEqual(list(out.rglob("stale*")), [])
            tag = sys.implementation.cache_tag
            self.assertTrue((out / "__pycache__" / f"handler.{tag}.pyc").exists())
            self.assertTrue((out / "pkg" / "__pycache__" / f"mod.{tag}.pyc").exists())

    def test_two_builds_are_byte_identical(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = self._source(Path(tmp))
            first, second = Path(tmp) / "a", Path(tmp) / "b"
            build_package.build(first, source=source, runtime=sys.version_info[:2])
            build_package.build(second, source=source, runtime=sys.version_info[:2])
            for path in sorted(first.rglob("*.pyc")):
                self.assertEqual(path.read_bytes(), (second / path.relative_to(first)).read_bytes(), path.name)

    def test_built_bytecode_is_what_python_actually_runs(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = self._source(Path(tmp))
            out = Path(tmp) / "out"
            build_package.build(out, source=source, runtime=sys.version_info[:2])
            # Change the source without rebuilding: unchecked bytecode still wins,
            # which is exactly what makes it immune to zip-extraction timestamps.
            (out / "handler.py").write_text("VALUE = 0\n", encoding="utf-8")
            result = subprocess.run(
                [sys.executable, "-c", "import handler; print(handler.VALUE)"],
                cwd=out, capture_output=True, text=True, check=True,
            )
            self.assertEqual(result.stdout.strip(), "42")

    def test_runtime_version_is_read_from_terraform(self):
        major, minor = build_package.lambda_runtime_version()
        declared = f'runtime       = "python{major}.{minor}"'
        self.assertIn(declared, build_package.MAIN_TF.read_text(encoding="utf-8"))
        self.assertGreaterEqual((major, minor), (3, 10))


class _FakeLogs:
    def __init__(self, statuses, rows):
        self.statuses = list(statuses)
        self.rows = rows
        self.started = None

    def start_query(self, **kwargs):
        self.started = kwargs
        return {"queryId": "q-1"}

    def get_query_results(self, *, queryId):
        status = self.statuses.pop(0)
        return {"status": status, "results": self.rows if status == "Complete" else []}


class LambdaReportTests(unittest.TestCase):
    ROWS = [[{"field": "route", "value": "GET /me"}, {"field": "p95_ms", "value": "12.5"}, {"field": "@ptr", "value": "x"}]]

    def test_query_waits_for_completion_and_flattens_rows(self):
        logs = _FakeLogs(["Running", "Running", "Complete"], self.ROWS)
        rows = lambda_report.run_query(
            logs, log_group="/aws/lambda/fn", query="q", start=1, end=2, sleep=lambda _s: None
        )
        self.assertEqual(rows, [{"route": "GET /me", "p95_ms": "12.5"}])
        self.assertEqual(logs.started["logGroupName"], "/aws/lambda/fn")

    def test_failed_query_stops_the_report(self):
        with self.assertRaises(SystemExit):
            lambda_report.run_query(
                _FakeLogs(["Failed"], []), log_group="g", query="q", start=1, end=2, sleep=lambda _s: None
            )

    def test_advice_reads_cold_starts_and_memory(self):
        notes = lambda_report.advice(
            {"invokes": "200", "cold_starts": "20", "init_p95_ms": "1800", "max_memory_mb": "240", "memory_size_mb": "256"}
        )
        text = " ".join(notes)
        self.assertIn("20 of 200", text)
        self.assertIn("bytecode", text)
        self.assertIn("Raise lambda_memory_size", text)
        self.assertEqual(lambda_report.advice({}), [])

    def test_empty_result_says_why(self):
        self.assertIn("no rows", lambda_report.format_table([], ["route"]))
        table = lambda_report.format_table([{"route": "GET /me", "p95_ms": "12.5"}], ["route", "p95_ms"])
        self.assertEqual(table.splitlines()[1].split(), ["GET", "/me", "12.5"])

    def test_report_queries_use_fields_the_request_log_writes(self):
        import telemetry

        record = telemetry.build_record(
            request_id="r", method="GET", route="GET /me", group="read", status=200, latency_ms=1.0
        )
        for field in ("route", "LatencyMs", "ServerErrors", "coldStart", "event"):
            self.assertIn(field, record)
            self.assertIn(field, lambda_report.ROUTE_QUERY)


if __name__ == "__main__":
    unittest.main()
