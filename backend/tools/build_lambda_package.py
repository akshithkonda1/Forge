#!/usr/bin/env python3
"""Build the Lambda package with bytecode included.

By default Terraform zips ``backend/infra/lambda`` as source only, so every
cold start compiles each module it imports. ``cold_start_probe.py`` puts that
at roughly three quarters of import time. This script writes a copy of the
package with ``__pycache__`` already filled in:

    python3.12 backend/tools/build_lambda_package.py
    terraform -chdir=backend/infra plan -var lambda_package_dir=build/package

Two things make that safe to ship:

* **The interpreter must match the Lambda runtime.** Bytecode is specific to
  a Python minor version; built with any other, Lambda would ignore it and
  quietly compile from source again. The script refuses to run on a
  different version (``--allow-version-mismatch`` exists for trying the
  script out, not for deploying).
* **The bytecode is deterministic.** It is written in ``unchecked-hash`` mode:
  no timestamps inside, so the same sources always produce the same zip and
  Terraform's ``source_code_hash`` only changes when the code does. It also
  means Python trusts the bytecode without comparing file times, which a zip
  extraction would not preserve.
"""

from __future__ import annotations

import argparse
import compileall
import py_compile
import re
import shutil
import sys
from pathlib import Path

BACKEND = Path(__file__).resolve().parents[1]
SOURCE = BACKEND / "infra" / "lambda"
DEFAULT_OUTPUT = BACKEND / "infra" / "build" / "package"
MAIN_TF = BACKEND / "infra" / "main.tf"

_IGNORED = shutil.ignore_patterns("__pycache__", "*.pyc", "*.pyo", ".DS_Store")


def lambda_runtime_version(main_tf: Path = MAIN_TF) -> tuple[int, int]:
    """The Python version of the runtime the function is declared with."""
    found = re.search(r'runtime\s*=\s*"python(\d+)\.(\d+)"', main_tf.read_text(encoding="utf-8"))
    if not found:
        raise SystemExit(f"No python runtime found in {main_tf}.")
    return int(found.group(1)), int(found.group(2))


def build(output: Path, *, source: Path = SOURCE, allow_version_mismatch: bool = False,
          runtime: tuple[int, int] | None = None) -> int:
    """Copy ``source`` to ``output`` and compile it. Returns the number of modules."""
    wanted = runtime or lambda_runtime_version()
    running = sys.version_info[:2]
    if running != wanted and not allow_version_mismatch:
        raise SystemExit(
            f"This is Python {running[0]}.{running[1]}; the Lambda runtime is "
            f"{wanted[0]}.{wanted[1]}. Bytecode from another version is ignored at "
            f"runtime. Run this with python{wanted[0]}.{wanted[1]}."
        )

    if output.exists():
        shutil.rmtree(output)
    shutil.copytree(source, output, ignore=_IGNORED)
    ok = compileall.compile_dir(
        str(output),
        quiet=1,
        # No timestamps in the file, and none consulted when it is loaded.
        invalidation_mode=py_compile.PycInvalidationMode.UNCHECKED_HASH,
        # Recorded paths are relative, so the build directory does not leak
        # into tracebacks or change the bytes from one machine to the next.
        stripdir=str(output),
    )
    if not ok:
        raise SystemExit("A module failed to compile; the package was not built.")
    return len(list(output.rglob("*.pyc")))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--allow-version-mismatch", action="store_true")
    args = parser.parse_args(argv)
    count = build(args.output, allow_version_mismatch=args.allow_version_mismatch)
    print(f"Built {args.output} with bytecode for {count} modules.")
    try:
        relative = args.output.resolve().relative_to((BACKEND / "infra").resolve())
        print(f"Deploy it with: -var lambda_package_dir={relative}")
    except ValueError:
        print("Deploy it with -var lambda_package_dir=<that path, relative to backend/infra>.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
