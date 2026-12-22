"""ARIA SimRunner — single entry point.

Runs the full offline pipeline against one archetype, a tier, or all 26:

    python -m backend.simrunner                       # tier 1 (fast sanity)
    python -m backend.simrunner --test-ready --tier 1 --gate  # dummy = iOS Test-Ready path
    python -m backend.simrunner --model <model_id>
    python -m backend.simrunner --tier 3
    python -m backend.simrunner --all

Model archetypes (named styles + full Bedrock text library):

    python -m backend.simrunner --list-model-archetypes
    python -m backend.simrunner --model-archetype grok-direct --tier 1
    python -m backend.simrunner --model-archetype global.xai.grok-4.7 --tier 1
    python -m backend.simrunner --matrix --tier 1            # user × named styles
    python -m backend.simrunner --matrix-bedrock --tier 1    # user × every Bedrock text model

Real-config live evaluation (needs boto3 + real AWS credentials; --check-config
alone does not):

    python -m backend.simrunner --check-config               # print ARIA's real Terraform config, exit
    python -m backend.simrunner --isometric --live            # real Bedrock call, refuses if Bedrock is off
    python -m backend.simrunner --isometric --live --force-live  # test model capability regardless
"""

from __future__ import annotations

import argparse
import os
import re

from .aria_simrunner import _stats, baseline, diagnostics, model_archetypes, query_router, report_builder, terraform_config
from .aria_simrunner.aria_engine import ARIAEngine, LiveConfigError
from .aria_simrunner.aria_evaluator import DimensionScores, evaluate
from .aria_simrunner.aria_generator import get_queries_for_tier
from .aria_simrunner.determinism_checker import check_determinism
from .aria_simrunner.stability_analyzer import analyze
from .backend_simulator import bedrock_catalog, model_registry
from .backend_simulator.behavior_engine import generate_stream
from .backend_simulator.data_generator import build_context

_HERE = os.path.dirname(os.path.abspath(__file__))
_REPORTS_DIR = os.path.join(_HERE, "reports")
_BASELINES_DIR = os.path.join(_HERE, "baselines")
_TEST_READY_BASELINES_DIR = os.path.join(_HERE, "baselines", "test_ready")
_TEST_READY_REPORTS_DIR = os.path.join(_HERE, "reports", "test_ready")
_CONFIG_PATH = os.path.join(_HERE, "sim_config.yaml")
_DIM_NAMES = list(DimensionScores.WEIGHTS)

_DEFAULTS = {
    "seed": 42,
    "seed_count": 1,
    "snapshot_days": [7, 14, 21, 29],
    "determinism_sample_size": 5,
    "use_real_api": False,
    "strict_live": False,
    "report_format": "both",
    "engine_model": None,
    "engine_models": None,
    "gate_max_drop": 3.0,
    "model_archetype": "baseline",
}


# --- minimal YAML subset loader (stdlib only) -------------------------------

def _parse_scalar(s: str):
    s = s.strip()
    if s.lower() in ("true", "false"):
        return s.lower() == "true"
    if re.fullmatch(r"-?\d+", s):
        return int(s)
    if re.fullmatch(r"-?\d+\.\d+", s):
        return float(s)
    if s.startswith("[") and s.endswith("]"):
        inner = s[1:-1].strip()
        return [_parse_scalar(x) for x in inner.split(",")] if inner else []
    return s.strip("\"'")


def _parse_yaml(text: str) -> dict:
    root: dict = {}
    nested: dict | None = None
    for raw in text.splitlines():
        line = raw.split("#", 1)[0].rstrip()
        if not line.strip():
            continue
        indent = len(line) - len(line.lstrip())
        key, _, val = line.strip().partition(":")
        key = key.strip()
        if indent == 0:
            if val.strip() == "":
                nested = {}
                root[key] = nested
            else:
                root[key] = _parse_scalar(val)
                nested = None
        elif nested is not None:
            nested[key] = _parse_scalar(val)
    return root


def _validate_config(config: dict) -> dict:
    """Coerce types and clamp ranges so a malformed sim_config.yaml never crashes
    a run or produces nonsense — fall back to the default for any bad value."""
    out = dict(_DEFAULTS)
    out.update(config)

    try:
        out["seed"] = int(out.get("seed", 42))
    except (TypeError, ValueError):
        out["seed"] = 42

    days = out.get("snapshot_days", _DEFAULTS["snapshot_days"])
    if not isinstance(days, (list, tuple)):
        days = _DEFAULTS["snapshot_days"]
    clean = sorted({int(d) for d in days if isinstance(d, (int, float)) and 0 <= int(d) <= 29})
    out["snapshot_days"] = clean or list(_DEFAULTS["snapshot_days"])

    try:
        out["determinism_sample_size"] = max(1, int(out.get("determinism_sample_size", 5)))
    except (TypeError, ValueError):
        out["determinism_sample_size"] = 5

    if out.get("report_format") not in ("text", "json", "both"):
        out["report_format"] = "both"
    out["use_real_api"] = bool(out.get("use_real_api", False))
    out["strict_live"] = bool(out.get("strict_live", False))

    em = out.get("engine_model")
    out["engine_model"] = str(em) if em and str(em).strip().lower() not in ("none", "null", "") else None
    ems = out.get("engine_models")
    out["engine_models"] = {str(k): str(v) for k, v in ems.items()} if isinstance(ems, dict) else None

    try:
        out["seed_count"] = max(1, int(out.get("seed_count", 1)))
    except (TypeError, ValueError):
        out["seed_count"] = 1
    try:
        out["gate_max_drop"] = max(0.0, float(out.get("gate_max_drop", 3.0)))
    except (TypeError, ValueError):
        out["gate_max_drop"] = 3.0

    ma_id = str(out.get("model_archetype") or "baseline").strip()
    try:
        model_archetypes.get(ma_id)
        out["model_archetype"] = ma_id
    except KeyError:
        out["model_archetype"] = "baseline"
    return out


def load_config(path: str = _CONFIG_PATH) -> dict:
    config = dict(_DEFAULTS)
    if os.path.exists(path):
        try:
            with open(path, encoding="utf-8") as fh:
                config.update({k: v for k, v in _parse_yaml(fh.read()).items() if v is not None})
        except OSError:
            pass
    if os.getenv("USE_REAL_API", "").lower() == "true":
        config["use_real_api"] = True
    if os.getenv("SIMRUNNER_STRICT_LIVE", "").lower() == "true":
        config["strict_live"] = True
    env_model = os.getenv("SIMRUNNER_ENGINE_MODEL")
    if env_model:
        config["engine_model"] = env_model
    env_arch = os.getenv("SIMRUNNER_MODEL_ARCHETYPE")
    if env_arch:
        config["model_archetype"] = env_arch
    return _validate_config(config)


# --- pipeline ---------------------------------------------------------------

def _eval_seed(model: dict, config: dict, engine: ARIAEngine, seed: int):
    profile = model["behavioral_profile"]
    tier = model["difficulty_tier"]

    stream = generate_stream(profile, seed=seed)
    snapshot_days = [d for d in config["snapshot_days"] if 0 <= d < len(stream)]
    queries = get_queries_for_tier(tier)
    contexts = {day: build_context(stream, profile, day) for day in snapshot_days}

    results = []
    run_id = 0
    for day in snapshot_days:
        context = contexts[day]
        for query in queries:
            response = engine.respond(query, context, seed=seed)
            results.append(evaluate(run_id, query, tier, context, response))
            run_id += 1
    return results, contexts, snapshot_days, queries, stream


def run_model(
    model: dict,
    config: dict,
    engine: ARIAEngine,
    config_report: dict | None = None,
    reports_dir: str | None = None,
    quiet_pass: bool = False,
) -> dict:
    profile = model["behavioral_profile"]
    tier = model["difficulty_tier"]
    seed = int(config["seed"])
    seed_count = int(config["seed_count"])

    runs = []
    primary = None
    for i in range(seed_count):
        artifacts = _eval_seed(model, config, engine, seed + i)
        runs.append(analyze(artifacts[0]))
        if i == 0:
            primary = artifacts

    primary_results, contexts, snapshot_days, queries, stream = primary
    stability = runs[0]
    diagnostic, _turns = diagnostics.diagnose(primary_results)

    multiseed = None
    if seed_count > 1:
        multiseed = {
            "seed_count": seed_count,
            "composite": _stats.summarize([r.overall_composite for r in runs]),
            "dimensions": {
                dim: _stats.summarize([getattr(r.dimension_averages, dim) for r in runs])
                for dim in _DIM_NAMES
            },
        }

    determinism = None
    if not config["use_real_api"]:
        sample_n = int(config["determinism_sample_size"])
        sample_ctx = contexts[max(snapshot_days)] if snapshot_days else build_context(stream, profile)
        samples = [(tier, q, sample_ctx) for q in queries[:sample_n]]
        determinism = check_determinism(engine, samples, seed=seed)

    engine_model = engine.detect_model()
    out_dir = reports_dir or _REPORTS_DIR
    paths = report_builder.save_reports(
        model, stability, determinism, primary_results, out_dir, config["report_format"],
        engine_model=engine_model, diagnostic=diagnostic, multiseed=multiseed, config_report=config_report,
    )

    det_rate = determinism.semantic_determinism_rate if determinism else None
    det_str = f"{det_rate}%" if det_rate is not None else "skipped (real-API)"

    label = model["display_name"] + ("  [derived]" if model.get("derived") else "")
    arch_label = engine.archetype.display_name if engine.archetype.id != "baseline" else None
    mark = "✅" if diagnostic.passed else "⛔"
    if not quiet_pass or not diagnostic.passed:
        print(f"  {label}" + (f"  ×  {arch_label}" if arch_label else ""))
        print(f"    Grade {stability.overall_grade}  ({stability.overall_composite}/100)  "
              f"· {stability.total_runs} evals · determinism {det_str}")
        print(f"    verdict: {mark} {diagnostic.verdict}  ·  pass rate {diagnostic.pass_rate}%")
        if multiseed:
            c = multiseed["composite"]
            print(f"    multi-seed: {c.mean} ± {c.stdev} over {seed_count} seeds "
                  f"({'stable' if c.stable else 'UNSTABLE — high variance'})")
        print(f"    engine: {engine_model}")
        if diagnostic.mission_critical:
            print(f"    ⛔ {len(diagnostic.mission_critical)} mission-critical failure(s) — must fix before ship")
        elif stability.critical_failures:
            print(f"    ⚠ {len(stability.critical_failures)} critical failure(s)")
        for path in paths:
            print(f"    → {os.path.relpath(path, _HERE)}")

    rec = baseline.record(model, stability, diagnostic, det_rate)
    rec.update({
        "display_name": model["display_name"],
        "engine_model": engine_model,
        "model_archetype": engine.archetype.id,
        "model_archetype_name": engine.archetype.display_name,
        "bedrock_model_id": engine.archetype.bedrock_model_id,
        "derived": bool(model.get("derived")),
        "consumer_stability_grade": stability.consumer_stability_grade,
        "epistemic_rigor_grade": stability.epistemic_rigor_grade,
        "critical_failures": len(stability.critical_failures),
    })
    return rec


# The two isometric archetypes live in different tiers (3 and 4) alongside
# four unrelated personas each, so --tier alone can't select just these two.
_ISOMETRIC_MODEL_IDS = ("mistral.mistral-large-2-isometric", "meta.llama4-maverick-isometric-confound")


def _select_models(args) -> list[dict]:
    if args.model:
        return [model_registry.resolve_archetype(args.model)]
    if args.isometric:
        return [model_registry.get_model(mid) for mid in _ISOMETRIC_MODEL_IDS]
    if args.all:
        return list(model_registry.BEDROCK_MODEL_REGISTRY)
    if args.tier:
        return model_registry.get_models_by_tier(args.tier)
    return model_registry.get_models_by_tier(1)


def matches_production_routing(engine: ARIAEngine) -> bool:
    """Whether this engine's active models are the real, unpinned /ai/chat
    routing table -- so a report can never let a pinned --model-archetype
    masquerade as testing the real configuration."""
    return engine.active_models() == query_router.ROUTING_MODELS


def _print_catalog() -> None:
    print("ARIA SimRunner — 23 curated *user* archetypes (use a model_id with --model);")
    print("any Bedrock model id also works via --model (see --list-bedrock).")
    for tier in range(1, 6):
        print(f"\nTier {tier}:")
        for model in model_registry.get_models_by_tier(tier):
            print(f"  {model['model_id']:<42} {model['display_name']}")


def _print_model_archetypes() -> None:
    styles = model_archetypes.list_archetypes(styles_only=True)
    bedrock = model_archetypes.list_archetypes(bedrock_only=True)
    print("ARIA SimRunner — model archetypes (use with --model-archetype)\n")
    print(f"Named behavioral styles ({len(styles)}):")
    print("  Stress specific failure modes of the underlying model tendency.\n")
    for arch in styles:
        print(f"  {arch.id:<22} {arch.display_name}")
        print(f"    {arch.description}\n")
    print(f"Bedrock text models ({len(bedrock)}) — full library, each is a first-class archetype:")
    print("  Selecting one pins that model for real-API runs and applies its provider profile.\n")
    current_provider = None
    for arch in bedrock:
        if arch.provider != current_provider:
            current_provider = arch.provider
            print(f"  [{current_provider}]")
        mid = arch.bedrock_model_id or arch.id
        print(f"    {mid:<46} {arch.model_class or '':<10} {arch.display_name}")
    print(f"\nTotal model archetypes: {len(styles) + len(bedrock)}")


def _print_bedrock_catalog() -> None:
    catalog = bedrock_catalog.load_catalog()
    text_n = sum(1 for m in catalog if m.modality == "text")
    print(f"AWS Bedrock catalog — {len(catalog)} models ({text_n} text; any text id works as --model-archetype):")
    for provider in bedrock_catalog.providers():
        print(f"\n{provider}:")
        for m in [x for x in catalog if x.provider == provider]:
            print(f"  {m.model_id:<46} {m.model_class:<10} {m.modality}")


def _print_diffs(diffs) -> None:
    for d in diffs:
        if d.missing_baseline:
            print(f"  + {d.model_id}: new (no baseline) → grade {d.grade_to}")
            continue
        arrow = "→" if d.grade_from != d.grade_to else "="
        sign = "+" if d.composite_delta >= 0 else ""
        line = (f"  · {d.model_id}: composite {sign}{d.composite_delta}, "
                f"grade {d.grade_from}{arrow}{d.grade_to}")
        if d.new_mission_critical:
            line += f", +{len(d.new_mission_critical)} mission-critical"
        if d.resolved_mission_critical:
            line += f", -{len(d.resolved_mission_critical)} resolved"
        print(line)


def _run_test_ready(args) -> int:
    """Dummy orchestrator smoke — Test-Ready ARIA, never a production instance."""
    from .aria_simrunner.dummy_orchestrator import (
        REASONING_SOURCE,
        refuse_if_cloud,
        run_smoke,
    )

    try:
        refuse_if_cloud()
    except RuntimeError as exc:
        print(f"error: {exc}")
        return 2

    print("ARIA Test-Ready — dummy orchestrator (SimRunner stub, no Bedrock, no prod)")
    print("-" * 70)
    rows = run_smoke(args.message)
    failed = 0
    for row in rows:
        source = row.get("reasoning_source")
        workers = ", ".join(
            w["kind"] + (f"·{w['subject']}" if w.get("subject") else "")
            for w in row.get("workers") or []
        )
        ok = source == REASONING_SOURCE and row.get("test_ready") is True
        mark = "ok" if ok else "FAIL"
        if not ok:
            failed += 1
        print(f"  [{mark}] agents={workers or row.get('agent')}  source={source}")
        prose = (row.get("prose_summary") or "")[:120]
        if prose:
            print(f"         {prose}")
    if args.gate and failed:
        print(f"gate: {failed} test-ready turn(s) did not use the dummy orchestrator")
        return 2
    print(f"test-ready: {len(rows) - failed}/{len(rows)} turns on {REASONING_SOURCE}")
    return 0 if not failed else 2


def _run_voice_check(args) -> int:
    """Test ARIA's actual voice: for each curated turn, does the reply the
    dummy orchestrator generates from real synthetic data read as human or
    as data-driven?"""
    from .aria_simrunner.dummy_orchestrator import refuse_if_cloud, run_voice_diagnostics

    try:
        refuse_if_cloud()
    except RuntimeError as exc:
        print(f"error: {exc}")
        return 2

    print("ARIA voice check — human vs. data-driven (dummy orchestrator, real synthetic data)")
    print("-" * 70)
    report = run_voice_diagnostics(args.message)
    for turn in report["turns"]:
        print(f"  [{turn['verdict']}] {turn['agent']}: {turn['message']!r}")
        print(f"         {turn['reply']}")
        for line in turn["evidence"]:
            print(f"         - {line}")
    summary = report["summary"]
    print(
        f"voice check: {summary['human']} human, {summary['data_driven']} data_driven, "
        f"{summary['mixed']} mixed (of {summary['total']})"
    )
    if args.gate and summary["data_driven"]:
        print(f"gate: {summary['data_driven']} turn(s) read as data-driven")
        return 2
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="backend.simrunner",
        description="ARIA SimRunner — offline evaluation harness",
    )
    parser.add_argument("--list", action="store_true", help="list the 26 curated user archetypes and exit")
    parser.add_argument("--list-bedrock", action="store_true", help="list the full Bedrock model catalog and exit")
    parser.add_argument(
        "--list-model-archetypes",
        action="store_true",
        help="list named styles + every Bedrock text model archetype and exit",
    )
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--model", help="user archetype model_id OR any Bedrock catalog id")
    group.add_argument("--tier", type=int, choices=[1, 2, 3, 4, 5], help="test all user archetypes in a tier")
    group.add_argument("--all", action="store_true", help="test all 26 user archetypes")
    group.add_argument("--isometric", action="store_true",
                        help="test just the 2 isometric archetypes (tiers 3+4 each mix in 4 unrelated others)")
    parser.add_argument(
        "--model-archetype",
        default=None,
        metavar="ID",
        help="model archetype: named style OR any Bedrock text model_id (default: baseline)",
    )
    matrix = parser.add_mutually_exclusive_group()
    matrix.add_argument(
        "--matrix",
        action="store_true",
        help="run selected user archetypes × every *named* model style (fast)",
    )
    matrix.add_argument(
        "--matrix-bedrock",
        action="store_true",
        help="run selected user archetypes × every Bedrock *text* model (~40+)",
    )
    parser.add_argument("--seeds", type=int, default=None,
                        help="number of seeds for multi-seed confidence (overrides config seed_count)")
    parser.add_argument("--baseline", nargs="?", const=_BASELINES_DIR, default=None, metavar="DIR",
                        help="write golden baseline snapshots (default dir: baselines/)")
    parser.add_argument("--compare", nargs="?", const=_BASELINES_DIR, default=None, metavar="DIR",
                        help="diff this run against a committed baseline (default dir: baselines/)")
    parser.add_argument("--gate", action="store_true",
                        help="fail (exit 2) on a composite regression, a new mission-critical, or a tier-1 HOLD")
    parser.add_argument("--check-config", action="store_true",
                        help="print ARIA's real Terraform-configured AI behavior and exit (no boto3/AWS needed)")
    parser.add_argument("--live", action="store_true",
                        help="call the real configured Bedrock model instead of the offline stub; "
                             "refuses (exit 2) if the real config has Bedrock off, unless --force-live")
    parser.add_argument("--force-live", action="store_true",
                        help="with --live, test model capability even when aria_bedrock_enabled=False "
                             "in the real config (will not reflect current production /ai/chat behavior)")
    parser.add_argument(
        "--test-ready",
        action="store_true",
        help="run the dummy ARIA orchestrator (SimRunner stub, no production instance)",
    )
    parser.add_argument(
        "--message",
        action="append",
        default=None,
        help="with --test-ready or --voice-check, a prompt to orchestrate (repeatable)",
    )
    parser.add_argument(
        "--voice-check",
        action="store_true",
        help="test whether the dummy orchestrator's replies read as human or data-driven",
    )
    parser.add_argument(
        "--only-held",
        action="store_true",
        help="only print HOLD / failing persona details in terminal output",
    )
    parser.add_argument(
        "--failures",
        action="store_true",
        help="print the consolidated _failures.log to stdout after the run",
    )
    args = parser.parse_args(argv)

    eval_scope = bool(args.tier or args.all or args.model or args.isometric)
    if args.test_ready and not eval_scope:
        return _run_test_ready(args)
    if args.voice_check:
        return _run_voice_check(args)

    if args.list:
        _print_catalog()
        return 0
    if args.list_bedrock:
        _print_bedrock_catalog()
        return 0
    if args.list_model_archetypes:
        _print_model_archetypes()
        return 0
    if args.check_config:
        print(terraform_config.render_text(terraform_config.load()))
        return 0

    if args.force_live and not args.live:
        print("error: --force-live requires --live")
        return 2
    if args.live and (args.matrix or args.matrix_bedrock):
        print("error: --live cannot be combined with --matrix/--matrix-bedrock "
              "(a live matrix sweep would abort on the first archetype "
              "whose Bedrock model isn't enabled for this account).")
        return 2

    config = load_config()
    if args.seeds is not None:
        config["seed_count"] = max(1, args.seeds)
    if args.model_archetype:
        try:
            model_archetypes.get(args.model_archetype)
        except KeyError as exc:
            print(f"error: {exc}")
            return 2
        config["model_archetype"] = args.model_archetype.strip()

    config_report = None
    if args.live:
        tf_config = terraform_config.load()
        config_report = terraform_config.to_dict(tf_config)
        print(terraform_config.render_text(tf_config))
        if not tf_config.bedrock_live_for_chat and not args.force_live:
            print("error: aria_bedrock_enabled=False in the real config — POST /ai/chat "
                  "would not call live Bedrock right now. Pass --force-live to test model "
                  "capability anyway (this will NOT reflect current production behavior).")
            return 2
        if not tf_config.bedrock_live_for_chat:
            print("NOTE: --force-live set — testing MODEL CAPABILITY, not current "
                  "production /ai/chat behavior (aria_bedrock_enabled=False).")
        config["use_real_api"] = True
        config["strict_live"] = True

    try:
        models = _select_models(args)
    except KeyError:
        print(f"error: unknown model {args.model!r}.")
        print("Run `python -m backend.simrunner --list` (user archetypes) or `--list-bedrock` (full catalog).")
        return 2

    if args.matrix_bedrock:
        arch_ids = [
            a.bedrock_model_id or a.id
            for a in model_archetypes.list_archetypes(bedrock_only=True)
        ]
    elif args.matrix:
        arch_ids = [a.id for a in model_archetypes.list_archetypes(styles_only=True)]
    else:
        arch_ids = [config["model_archetype"]]

    scope = args.model or (
        "isometric (2 archetypes)" if args.isometric else
        f"tier {args.tier}" if args.tier else
        ("all 26" if args.all else "tier 1 (default)")
    )
    arch_scope = ", ".join(arch_ids) if len(arch_ids) <= 3 else f"{len(arch_ids)} model archetypes"
    product = bool(args.test_ready)
    reports_dir = _TEST_READY_REPORTS_DIR if product else _REPORTS_DIR
    print(f"ARIA SimRunner — scope: {scope}  ·  model_archetype={arch_scope}  ·  "
          f"real_api={config['use_real_api']}  ·  engine={'dummy' if product else 'stub'}  ·  "
          f"seed={config['seed']}  ·  seeds={config['seed_count']}")
    print("-" * 70)

    records: list[dict] = []
    try:
        for arch_id in arch_ids:
            if product:
                from .aria_simrunner.dummy_orchestrator import DummyARIAEngine
                engine = DummyARIAEngine()
            else:
                engine = ARIAEngine(
                    use_real_api=bool(config["use_real_api"]),
                    engine_models=config.get("engine_models"),
                    engine_model=config.get("engine_model"),
                    model_archetype=arch_id,
                    strict_live=bool(config.get("strict_live", False)),
                )
            if len(arch_ids) > 1:
                print(f"\n─ model archetype: {engine.archetype.display_name} ({arch_id}) ─")
            if args.live:
                routing_note = ("matches /ai/chat's real routing" if matches_production_routing(engine)
                                 else "pinned via --model/--model-archetype, NOT /ai/chat's real routing")
                print(f"Testing model(s): {', '.join(sorted(set(engine.active_models().values())))} — {routing_note}")
            for model in models:
                records.append(run_model(
                    model, config, engine, config_report=config_report,
                    reports_dir=reports_dir, quiet_pass=bool(args.only_held),
                ))
    except LiveConfigError as exc:
        print("-" * 70)
        print(f"LIVE CONFIG CHECK FAILED: {exc}")
        return 3

    print("-" * 70)
    if len(records) > 1:
        avg = round(sum(s["composite"] for s in records) / len(records), 1)
        det_vals = [s["determinism_rate"] for s in records if s.get("determinism_rate") is not None]
        det = f"{round(sum(det_vals) / len(det_vals), 1)}%" if det_vals else "n/a (real-API)"
        crit = sum(s["critical_failures"] for s in records)
        mc = sum(s["mission_critical_count"] for s in records)
        held = sum(1 for s in records if not s["system_passed"])
        path = report_builder.save_combined_summary(records, reports_dir, config_report=config_report)
        failure_log_path = report_builder.save_failure_log(records, reports_dir)
        print(f"Suite: {len(records)} runs · avg composite {avg}/100 · avg determinism {det} · "
              f"{crit} critical · {mc} mission-critical · {held} held")
        print(f"Combined summary → {os.path.relpath(path, _HERE)}")
        print(f"Failure log      → {os.path.relpath(failure_log_path, _HERE)}")
        if args.failures or (args.only_held and held > 0):
            print("-" * 70)
            with open(failure_log_path, encoding="utf-8") as fh:
                print(fh.read().rstrip())
        # Per-model-archetype SHIP/HOLD board (critical for --matrix / --matrix-bedrock).
        if len(arch_ids) > 1 or args.matrix or args.matrix_bedrock:
            print("-" * 70)
            diag = report_builder.matrix_diagnostics(records)
            report_builder.print_matrix_diagnostics(diag)
            diag_path = os.path.join(_REPORTS_DIR, "_matrix_diagnostics.json")
            import json as _json
            with open(diag_path, "w", encoding="utf-8") as fh:
                _json.dump(diag, fh, indent=2, default=str)
            print(f"Matrix diagnostics → {os.path.relpath(diag_path, _HERE)}")
    else:
        print(f"Done. Reports in {os.path.relpath(reports_dir, _HERE)}/")

    if args.baseline is not None:
        written = baseline.save(records, args.baseline)
        print(f"Baseline written: {len(written)} snapshot(s) → {os.path.relpath(args.baseline, _HERE)}/")

    compare_dir = None
    default_base = _TEST_READY_BASELINES_DIR if product else _BASELINES_DIR
    if args.gate:
        compare_dir = args.compare if args.compare is not None else default_base
    elif args.compare is not None:
        compare_dir = args.compare

    if compare_dir is not None:
        base = baseline.load(compare_dir)
        if not base:
            print(f"warning: no baseline found in {os.path.relpath(compare_dir, _HERE)}/ — run --baseline first.")
            if args.gate:
                passed, reasons = baseline.gate([], config["gate_max_drop"], records=records)
                if not passed:
                    print(f"⛔ Regression gate FAILED — {len(reasons)} issue(s):")
                    for reason in reasons:
                        print(f"    - {reason}")
                    return 2
            return 0
        diffs = baseline.compare(records, base)
        cpath = baseline.write_comparison(diffs, reports_dir)
        print("-" * 70)
        print(f"Comparison vs baseline → {os.path.relpath(cpath, _HERE)}")
        _print_diffs(diffs)
        if args.gate:
            passed, reasons = baseline.gate(diffs, config["gate_max_drop"], records=records)
            if passed:
                print(f"✅ Regression gate PASSED (max allowed drop {config['gate_max_drop']}).")
                return 0
            print(f"⛔ Regression gate FAILED — {len(reasons)} issue(s):")
            for reason in reasons:
                print(f"    - {reason}")
            return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
