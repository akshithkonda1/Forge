#!/usr/bin/env python3
"""Roll a published Lambda version out to the "live" alias, or roll it back.

Terraform publishes a new version on every apply (``backend/infra/main.tf``)
and API Gateway invokes the ``live`` alias (``backend/infra/deploy.tf``).

With ``enable_staged_deploys = true`` Terraform does not move the alias. This
tool starts the CodeDeploy rollout that does: traffic shifts to the new
version in steps, and CodeDeploy shifts it back by itself if the
Lambda-errors or API-5xx alarm fires on the way.

    python3 backend/tools/deploy_lambda.py --from-terraform backend/infra

CI runs ``--from-env --skip-if-unstaged`` (`.github/workflows/lambda-rollout.yml`).
The names come from SSM parameters written by this stack. The workflow does
not read Terraform state.
    python3 backend/tools/deploy_lambda.py --function forge-dev-api \\
        --app forge-dev-api --group forge-dev-api-live

Rolling back needs no CodeDeploy and works in either mode:

    python3 backend/tools/deploy_lambda.py --function forge-dev-api --rollback-to 41

Needs boto3 and AWS credentials. ``--dry-run`` prints what would happen and
changes nothing.
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import time
from typing import Any

TERMINAL_STATES = {"Succeeded", "Failed", "Stopped"}


def build_appspec(function_name: str, alias: str, current_version: str, target_version: str) -> str:
    """AppSpec for one Lambda alias shift, as CodeDeploy's inline revision."""
    return json.dumps(
        {
            "version": 0.0,
            "Resources": [
                {
                    "ForgeApi": {
                        "Type": "AWS::Lambda::Function",
                        "Properties": {
                            "Name": function_name,
                            "Alias": alias,
                            "CurrentVersion": str(current_version),
                            "TargetVersion": str(target_version),
                        },
                    }
                }
            ],
        }
    )


def latest_published_version(lambda_client, function_name: str) -> str:
    """Highest numbered version of the function. ``$LATEST`` is never a target."""
    versions: list[int] = []
    marker = None
    while True:
        kwargs: dict[str, Any] = {"FunctionName": function_name}
        if marker:
            kwargs["Marker"] = marker
        page = lambda_client.list_versions_by_function(**kwargs)
        for entry in page.get("Versions", []):
            if str(entry.get("Version", "")).isdigit():
                versions.append(int(entry["Version"]))
        marker = page.get("NextMarker")
        if not marker:
            break
    if not versions:
        raise SystemExit(f"{function_name} has no published versions yet.")
    return str(max(versions))


def plan_rollout(lambda_client, function_name: str, alias: str, target: str | None) -> tuple[str, str]:
    """``(current, target)`` versions for a rollout of ``alias``."""
    current = str(lambda_client.get_alias(FunctionName=function_name, Name=alias)["FunctionVersion"])
    chosen = str(target) if target else latest_published_version(lambda_client, function_name)
    if not chosen.isdigit():
        raise SystemExit(f"Target version must be a published version number, not {chosen!r}.")
    return current, chosen


def start_rollout(codedeploy, *, app: str, group: str, appspec: str, description: str) -> str:
    response = codedeploy.create_deployment(
        applicationName=app,
        deploymentGroupName=group,
        description=description[:100],
        revision={"revisionType": "AppSpecContent", "appSpecContent": {"content": appspec}},
    )
    return response["deploymentId"]


def wait_for_rollout(codedeploy, deployment_id: str, *, poll_seconds: float = 10.0,
                     timeout_seconds: float = 3600.0, sleep=time.sleep, log=print) -> str:
    """Poll until the deployment ends. Returns its final status."""
    waited = 0.0
    last = ""
    while True:
        info = codedeploy.get_deployment(deploymentId=deployment_id)["deploymentInfo"]
        status = info.get("status", "Unknown")
        if status != last:
            log(f"  {deployment_id}: {status}")
            last = status
        if status in TERMINAL_STATES:
            if status != "Succeeded":
                error = info.get("errorInformation") or {}
                rollback = info.get("rollbackInfo") or {}
                if error:
                    log(f"  reason: {error.get('code')}: {error.get('message')}")
                if rollback.get("rollbackMessage"):
                    log(f"  rollback: {rollback['rollbackMessage']}")
            return status
        if waited >= timeout_seconds:
            return "TimedOut"
        sleep(poll_seconds)
        waited += poll_seconds


def roll_back(lambda_client, function_name: str, alias: str, version: str, *, dry_run: bool, log=print) -> None:
    """Point the alias straight at ``version`` with no weighted routing."""
    if not str(version).isdigit():
        raise SystemExit(f"--rollback-to needs a published version number, not {version!r}.")
    current = lambda_client.get_alias(FunctionName=function_name, Name=alias)["FunctionVersion"]
    log(f"{function_name}:{alias} is on version {current}; moving to {version}.")
    if dry_run:
        log("Dry run: alias not changed.")
        return
    lambda_client.update_alias(
        FunctionName=function_name, Name=alias, FunctionVersion=str(version), RoutingConfig={"AdditionalVersionWeights": {}}
    )
    log("Done. All traffic is on the requested version.")


# The only outputs this tool reads. Never run `terraform output -json` with no
# name: state holds identity-provider secrets, and that prints all of them.
TERRAFORM_OUTPUTS = (
    "backend_lambda_name",
    "backend_lambda_live_alias",
    "backend_lambda_published_version",
    "codedeploy_app_name",
    "codedeploy_deployment_group_name",
)


# SSM rejects an empty string, so Terraform stores this when a value is unset
# (staged deploys off). It must not be treated as a real name.
_UNSET_VALUES = frozenset({"", "none", "null"})


def _present(value: str | None) -> str | None:
    if value is None:
        return None
    text = str(value).strip()
    if text.lower() in _UNSET_VALUES:
        return None
    return text


def outputs_from_env() -> dict[str, str | None]:
    """The five rollout names, from the environment.

    CI reads them from SSM parameters under ``/forge/rollout/``. It does not
    run ``terraform output``: that downloads the state file, and state holds
    identity-provider secrets.
    """
    mapping = {
        "backend_lambda_name": "FORGE_LAMBDA_NAME",
        "backend_lambda_live_alias": "FORGE_LAMBDA_ALIAS",
        "backend_lambda_published_version": "FORGE_LAMBDA_VERSION",
        "codedeploy_app_name": "FORGE_CODEDEPLOY_APP",
        "codedeploy_deployment_group_name": "FORGE_CODEDEPLOY_GROUP",
    }
    return {name: _present(os.environ.get(env_name)) for name, env_name in mapping.items()}


def terraform_outputs(directory: str, names: tuple[str, ...] = TERRAFORM_OUTPUTS) -> dict[str, str | None]:
    """Named outputs, one `terraform output -json NAME` each. An output the
    configuration does not declare (or that is null) comes back as None."""
    values: dict[str, str | None] = {}
    for name in names:
        result = subprocess.run(
            ["terraform", f"-chdir={directory}", "output", "-json", name],
            check=False, capture_output=True, text=True,
        )
        if result.returncode != 0:
            values[name] = None
            continue
        value = json.loads(result.stdout or "null")
        values[name] = None if value in ("", None) else str(value)
    return values


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--from-terraform", metavar="DIR", help="read names from `terraform output` in DIR")
    source.add_argument(
        "--from-env",
        action="store_true",
        help="read names from FORGE_LAMBDA_* and FORGE_CODEDEPLOY_* (SSM in CI; does not read Terraform state)",
    )
    parser.add_argument("--function", help="Lambda function name")
    parser.add_argument("--alias", default="live")
    parser.add_argument("--app", help="CodeDeploy application name")
    parser.add_argument("--group", help="CodeDeploy deployment group name")
    parser.add_argument("--target-version", help="version to roll out (default: latest published)")
    parser.add_argument("--rollback-to", metavar="VERSION", help="move the alias straight to VERSION and exit")
    parser.add_argument("--region")
    parser.add_argument("--no-wait", action="store_true", help="start the rollout and return")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument(
        "--skip-if-unstaged",
        action="store_true",
        help="exit 0 when there is no CodeDeploy application (enable_staged_deploys is off), for CI",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)

    if args.from_terraform or args.from_env:
        outputs = terraform_outputs(args.from_terraform) if args.from_terraform else outputs_from_env()
        args.function = args.function or outputs.get("backend_lambda_name")
        args.alias = outputs.get("backend_lambda_live_alias") or args.alias
        args.app = args.app or outputs.get("codedeploy_app_name")
        args.group = args.group or outputs.get("codedeploy_deployment_group_name")
        args.target_version = args.target_version or outputs.get("backend_lambda_published_version")
    if not args.function:
        raise SystemExit("Give --function, --from-terraform, or --from-env.")

    import boto3

    session = boto3.session.Session(region_name=args.region)
    lambda_client = session.client("lambda")

    if args.rollback_to:
        roll_back(lambda_client, args.function, args.alias, args.rollback_to, dry_run=args.dry_run)
        return 0

    if not args.app or not args.group:
        message = (
            "No CodeDeploy application/group. Staged rollouts need enable_staged_deploys = true; "
            "without it, `terraform apply` already moved the alias."
        )
        if args.skip_if_unstaged:
            print(message + " Nothing to do.")
            return 0
        raise SystemExit(message)

    current, target = plan_rollout(lambda_client, args.function, args.alias, args.target_version)
    if current == target:
        print(f"{args.function}:{args.alias} is already on version {target}. Nothing to roll out.")
        return 0
    print(f"Rolling {args.function}:{args.alias} from version {current} to {target}.")
    if args.dry_run:
        print("Dry run: no deployment created.")
        return 0

    codedeploy = session.client("codedeploy")
    deployment_id = start_rollout(
        codedeploy,
        app=args.app,
        group=args.group,
        appspec=build_appspec(args.function, args.alias, current, target),
        description=f"{args.function} {current} -> {target}",
    )
    print(f"Started deployment {deployment_id}.")
    if args.no_wait:
        return 0
    status = wait_for_rollout(codedeploy, deployment_id)
    if status == "Succeeded":
        print(f"Version {target} is live.")
        return 0
    print(f"Rollout ended as {status}. The alias is back on version {current} unless stated above.", file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
