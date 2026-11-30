#!/usr/bin/env python3
"""Read how a deployed Forge Lambda is actually performing.

Runs two CloudWatch Logs Insights queries over the function's log group and
prints the answers: how often it cold starts and how long that takes, and
latency per route from the request log ``telemetry.py`` writes.

    python3 backend/tools/lambda_report.py --function forge-dev-api --hours 24

Read-only. It sends no traffic to the API; it reports on the traffic that was
there. Needs boto3 and credentials allowed ``logs:StartQuery`` and
``logs:GetQueryResults`` on the group. Logs Insights bills for the bytes a
query scans, and the group keeps 7 or 14 days.

What to do with the numbers is in backend/infra/SCALING.md, "Measuring".
"""

from __future__ import annotations

import argparse
import time

COLD_START_QUERY = """
filter @type = "REPORT"
| stats count(*) as invokes,
        sum(ispresent(@initDuration)) as cold_starts,
        pct(@initDuration, 50) as init_p50_ms,
        pct(@initDuration, 95) as init_p95_ms,
        pct(@duration, 50) as duration_p50_ms,
        pct(@duration, 95) as duration_p95_ms,
        max(@maxMemoryUsed / 1000 / 1000) as max_memory_mb,
        max(@memorySize / 1000 / 1000) as memory_size_mb
""".strip()

ROUTE_QUERY = """
fields route, LatencyMs
| filter event = "request"
| stats count(*) as requests,
        pct(LatencyMs, 50) as p50_ms,
        pct(LatencyMs, 95) as p95_ms,
        pct(LatencyMs, 99) as p99_ms,
        sum(ServerErrors) as server_errors,
        sum(coldStart) as cold
  by route
| sort p95_ms desc
""".strip()


def run_query(logs, *, log_group: str, query: str, start: int, end: int,
              poll_seconds: float = 1.0, timeout_seconds: float = 120.0, sleep=time.sleep) -> list[dict[str, str]]:
    """Run one Logs Insights query and return its rows as plain dicts."""
    query_id = logs.start_query(
        logGroupName=log_group, startTime=start, endTime=end, queryString=query, limit=200
    )["queryId"]
    waited = 0.0
    while True:
        result = logs.get_query_results(queryId=query_id)
        status = result.get("status")
        if status == "Complete":
            return [
                {cell["field"]: cell.get("value", "") for cell in row if not cell["field"].startswith("@ptr")}
                for row in result.get("results", [])
            ]
        if status in {"Failed", "Cancelled", "Timeout", "Unknown"}:
            raise SystemExit(f"Logs Insights query ended as {status}.")
        if waited >= timeout_seconds:
            raise SystemExit("Logs Insights query did not finish in time.")
        sleep(poll_seconds)
        waited += poll_seconds


def _number(row: dict[str, str], key: str) -> float | None:
    try:
        return float(row.get(key, ""))
    except (TypeError, ValueError):
        return None


def advice(summary: dict[str, str]) -> list[str]:
    """Plain-language reading of the cold-start summary row."""
    notes: list[str] = []
    invokes = _number(summary, "invokes") or 0
    cold = _number(summary, "cold_starts") or 0
    init_p95 = _number(summary, "init_p95_ms")
    used = _number(summary, "max_memory_mb")
    size = _number(summary, "memory_size_mb")
    if invokes:
        notes.append(f"{cold:.0f} of {invokes:.0f} invokes were cold starts ({100 * cold / invokes:.1f}%).")
    if init_p95 is not None and init_p95 > 1000:
        notes.append(
            f"Cold-start init p95 is {init_p95:.0f} ms. Most of an init is compiling source; "
            "build the package with bytecode (backend/tools/build_lambda_package.py)."
        )
    if used is not None and size:
        share = used / size
        if share > 0.85:
            notes.append(f"Peak memory is {share:.0%} of the {size:.0f} MB limit. Raise lambda_memory_size.")
        elif share < 0.4:
            notes.append(
                f"Peak memory is {share:.0%} of the {size:.0f} MB limit. Memory also sets CPU, "
                "so only lower it if duration does not matter."
            )
    return notes


def format_table(rows: list[dict[str, str]], columns: list[str]) -> str:
    if not rows:
        return "(no rows — is the function receiving traffic, and is the request log enabled?)"
    widths = [max(len(col), *(len(str(row.get(col, ""))) for row in rows)) for col in columns]
    lines = ["  ".join(col.ljust(width) for col, width in zip(columns, widths))]
    for row in rows:
        lines.append("  ".join(str(row.get(col, "")).ljust(width) for col, width in zip(columns, widths)))
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--function", required=True, help="Lambda function name (its log group is /aws/lambda/<name>)")
    parser.add_argument("--hours", type=float, default=24.0)
    parser.add_argument("--region")
    args = parser.parse_args(argv)

    import boto3

    logs = boto3.session.Session(region_name=args.region).client("logs")
    end = int(time.time())
    start = end - int(args.hours * 3600)
    group = f"/aws/lambda/{args.function}"

    summary_rows = run_query(logs, log_group=group, query=COLD_START_QUERY, start=start, end=end)
    route_rows = run_query(logs, log_group=group, query=ROUTE_QUERY, start=start, end=end)

    print(f"{group}, last {args.hours:g} h\n")
    print("Cold starts and duration")
    print(format_table(summary_rows, [
        "invokes", "cold_starts", "init_p50_ms", "init_p95_ms",
        "duration_p50_ms", "duration_p95_ms", "max_memory_mb", "memory_size_mb",
    ]))
    for note in advice(summary_rows[0]) if summary_rows else []:
        print(f"- {note}")
    print("\nLatency by route (inside the function)")
    print(format_table(route_rows, ["route", "requests", "p50_ms", "p95_ms", "p99_ms", "server_errors", "cold"]))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
