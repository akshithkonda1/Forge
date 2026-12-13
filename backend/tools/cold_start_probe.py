#!/usr/bin/env python3
"""Measure what a Lambda cold start pays to import each route, on this machine.

The deployed zip leaves bytecode out (``backend/infra/main.tf`` excludes
``__pycache__`` so the package hash is stable), so every cold start compiles
the modules it imports from source. This probe answers two questions without
touching AWS:

* How much of a cold start is import, and for which routes?
* How much of that would shipping bytecode save?

For every route in the route table it starts a fresh interpreter, imports the
handler and that route's module, and times it twice: compiling from source
(what Lambda does today) and loading precompiled bytecode.

    python3 backend/tools/cold_start_probe.py
    python3 backend/tools/cold_start_probe.py --runs 5 --json

These are laptop numbers. A 256 MB arm64 Lambda is several times slower, so
read the *ratios* and the ranking, and take absolute times from the
``<prefix>/lambda/cold-starts`` Logs Insights query once the stack is deployed
(``backend/tools/lambda_report.py``).
"""

from __future__ import annotations

import argparse
import json
import os
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

LAMBDA_DIR = Path(__file__).resolve().parents[1] / "infra" / "lambda"

_CHILD = r"""
import importlib, json, sys, time
sys.path.insert(0, sys.argv[1])
start = time.perf_counter()
importlib.import_module("handler")
handler_ms = (time.perf_counter() - start) * 1000
start = time.perf_counter()
importlib.import_module(sys.argv[2])
route_ms = (time.perf_counter() - start) * 1000
ours = [m for m in sys.modules.values() if getattr(m, "__file__", None) and str(m.__file__).startswith(sys.argv[1])]
print(json.dumps({"handler_ms": handler_ms, "route_ms": route_ms, "modules": len(ours)}))
"""


def _run(module: str, *, pycache: str | None) -> dict:
    env = dict(os.environ)
    env.pop("PYTHONPATH", None)
    if pycache is None:
        # Compile from source every time, and leave nothing behind.
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        env["PYTHONPYCACHEPREFIX"] = tempfile.mkdtemp(prefix="forge-nopyc-")
    else:
        env.pop("PYTHONDONTWRITEBYTECODE", None)
        env["PYTHONPYCACHEPREFIX"] = pycache
    out = subprocess.run(
        [sys.executable, "-c", _CHILD, str(LAMBDA_DIR), module],
        check=True, capture_output=True, text=True, env=env,
    ).stdout
    return json.loads(out.strip().splitlines()[-1])


def route_modules() -> list[str]:
    sys.path.insert(0, str(LAMBDA_DIR))
    import route_table

    return sorted({route.module for route in route_table.ROUTES})


def probe(runs: int) -> list[dict]:
    results = []
    for module in route_modules():
        source = [_run(module, pycache=None) for _ in range(runs)]
        with tempfile.TemporaryDirectory(prefix="forge-pyc-") as cache:
            _run(module, pycache=cache)  # first run writes the bytecode
            compiled = [_run(module, pycache=cache) for _ in range(runs)]

        def total(sample: dict) -> float:
            return sample["handler_ms"] + sample["route_ms"]

        from_source = statistics.median(total(s) for s in source)
        from_bytecode = statistics.median(total(s) for s in compiled)
        results.append(
            {
                "module": module,
                "modules_loaded": source[0]["modules"],
                "from_source_ms": round(from_source, 1),
                "from_bytecode_ms": round(from_bytecode, 1),
                "saved_ms": round(from_source - from_bytecode, 1),
                "saved_pct": round(100 * (from_source - from_bytecode) / from_source, 0) if from_source else 0,
            }
        )
    return sorted(results, key=lambda row: row["from_source_ms"], reverse=True)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--runs", type=int, default=3, help="timed runs per module and mode (median is reported)")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args(argv)

    rows = probe(max(1, args.runs))
    if args.json:
        print(json.dumps(rows, indent=2))
        return 0
    print(f"{'route module':<24}{'modules':>8}{'source ms':>11}{'bytecode ms':>13}{'saved':>9}")
    for row in rows:
        print(
            f"{row['module']:<24}{row['modules_loaded']:>8}{row['from_source_ms']:>11}"
            f"{row['from_bytecode_ms']:>13}{row['saved_pct']:>8.0f}%"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
