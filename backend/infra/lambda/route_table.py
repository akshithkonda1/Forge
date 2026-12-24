"""The API's routes, declared once.

Every route used to be a branch in one long ``if`` chain in ``handler.py``,
and each branch applied auth, rate limits and body checks by hand. The checks
that got forgotten were the ones nobody could see were missing. Here a route
states what it needs and the dispatcher in ``handler.py`` applies it the same
way for all of them.

``shared/api-contracts.ts`` carries the same list as ``API_ROUTES`` for the
clients. ``tests/test_route_table.py`` fails when the two disagree.

Route modules are imported lazily, on first use: a ``/health`` or
``/dashboard`` cold start must not pay for ``aria_engine``, biometrics and the
Bedrock router at module load.
"""

from __future__ import annotations

import importlib
import re
from dataclasses import dataclass, field
from typing import Any, Callable

# Route groups. They drive the metrics dimension and say what a route costs:
#   system  no user data (health check, public catalog)
#   read    reads the caller's rows
#   write   writes the caller's rows
#   aria    reasons, and may spend model tokens
GROUP_SYSTEM = "system"
GROUP_READ = "read"
GROUP_WRITE = "write"
GROUP_ARIA = "aria"

AUTH_JWT = "jwt"
AUTH_PUBLIC = "public"


@dataclass(frozen=True)
class RateLimit:
    """Requests one user may make to a route per window."""

    action: str
    limit: int
    window_hours: int = 1


@dataclass(frozen=True)
class Request:
    """What a route handler is given. Identity comes only from the verified token."""

    method: str
    path: str
    user_id: str
    body: dict[str, Any]
    query: dict[str, Any]
    params: dict[str, str]
    event: dict[str, Any]

    def query_int(self, name: str, default: int, *, minimum: int = 1, maximum: int = 365) -> int:
        try:
            value = int(self.query.get(name, default))
        except (TypeError, ValueError):
            return default
        return max(minimum, min(maximum, value))


@dataclass(frozen=True)
class Route:
    method: str
    path: str
    """Literal path, or a template with ``{name}`` segments."""
    module: str
    """Dotted module holding the handler. Imported on first use."""
    call: Callable[[Any, Request], dict]
    """Adapter from ``Request`` to the handler's own signature. The handler is
    looked up on the module at call time, so tests can replace it."""
    group: str = GROUP_READ
    auth: str = AUTH_JWT
    aria_gated: bool = False
    """503 while the ARIA kill switch is on."""
    rate_limit: RateLimit | None = None
    body: tuple[tuple[str, str], ...] = ()
    """Required top-level body fields as ``(name, "object" | "array")``."""
    aliases: tuple[str, ...] = ()
    """Other literal paths that reach the same handler."""
    precheck: Callable[[], None] | None = None
    """Runs after auth and before the body is parsed."""
    pattern: re.Pattern[str] | None = field(default=None, compare=False)

    @property
    def key(self) -> str:
        return f"{self.method} {self.path}"

    def load(self):
        return importlib.import_module(self.module)


def _require_bedrock() -> None:
    """``/ai/router`` never parses a body or builds a router while Bedrock is off."""
    from ai_router import bedrock_enabled
    from http_responses import RouteError

    if not bedrock_enabled():
        raise RouteError(
            503,
            "Live AI routing is disabled. Set ARIA_BEDROCK_ENABLED to enable Amazon Bedrock.",
            code="bedrock_disabled",
        )


def _template_pattern(path: str) -> re.Pattern[str] | None:
    if "{" not in path:
        return None
    parts = re.split(r"\{([A-Za-z_][A-Za-z0-9_]*)\}", path)
    regex = ""
    for index, part in enumerate(parts):
        regex += f"(?P<{part}>[^/]+)" if index % 2 else re.escape(part)
    return re.compile(regex)


def _route(method: str, path: str, module: str, call: Callable[[Any, Request], dict], **options: Any) -> Route:
    return Route(method, path, module, call, pattern=_template_pattern(path), **options)


# Per-user ceilings for routes that write. Reads are left to the stage
# throttle; the AI routes enforce their own limits where they bind the user.
_WRITE = lambda action, limit: RateLimit(action=action, limit=limit)  # noqa: E731

ROUTES: tuple[Route, ...] = (
    # --- System: no user data ---------------------------------------------------
    _route(
        "GET", "/health", "routes.system",
        lambda m, r: m.handle_get_health(),
        group=GROUP_SYSTEM, auth=AUTH_PUBLIC,
    ),
    # Public product shelf — not user data. The phone merges this onto the
    # bundled catalog so a new SKU can appear without an App Store release.
    _route(
        "GET", "/devices/catalog", "routes.devices",
        lambda m, r: m.handle_get_devices_catalog(),
        group=GROUP_SYSTEM, auth=AUTH_PUBLIC,
    ),
    _route(
        "POST", "/devices/catalog/seen", "routes.devices",
        lambda m, r: m.handle_post_devices_seen(r.body, user_id=r.user_id),
        group=GROUP_WRITE, rate_limit=_WRITE("devices-seen", 60),
        body=(("devices", "array"),),
    ),

    # --- Account ----------------------------------------------------------------
    _route("GET", "/me", "routes.profile", lambda m, r: m.handle_get_me(r.user_id)),
    _route(
        "PUT", "/me/profile", "routes.profile",
        lambda m, r: m.handle_put_profile(r.user_id, r.body),
        group=GROUP_WRITE, rate_limit=_WRITE("profile-write", 120),
        body=(("profile", "object"),),
    ),
    _route(
        "GET", "/me/export", "routes.account",
        lambda m, r: m.handle_get_me_export(r.user_id, r.query),
        rate_limit=_WRITE("account-export", 60),
    ),
    _route(
        "DELETE", "/me", "routes.account",
        lambda m, r: m.handle_delete_me(r.user_id, username=_username(r.event)),
        group=GROUP_WRITE, rate_limit=_WRITE("account-delete", 10),
    ),
    # Encrypted account export: ciphertext only. Departure consume erases the account.
    _route(
        "POST", "/account/export", "routes.account_export",
        lambda m, r: m.handle_post_account_export(r.user_id, r.body),
        group=GROUP_WRITE, rate_limit=_WRITE("account-export-upload", 10),
    ),
    _route(
        "POST", "/account/export/consume", "routes.account_export",
        lambda m, r: m.handle_post_account_export_consume(r.user_id, r.body),
        group=GROUP_WRITE, rate_limit=_WRITE("account-export-consume", 10),
    ),

    # --- Reads --------------------------------------------------------------------
    _route(
        "GET", "/dashboard/today", "routes.dashboard",
        lambda m, r: m.handle_get_dashboard_today(r.user_id),
    ),
    _route(
        "GET", "/sleep", "routes.sleep",
        lambda m, r: m.handle_get_sleep(r.user_id, r.query_int("days", 14, maximum=90)),
    ),
    _route(
        "GET", "/workouts/today", "routes.workouts",
        lambda m, r: m.handle_get_workouts_today(r.user_id),
    ),
    _route(
        "GET", "/workouts/history", "routes.workouts",
        lambda m, r: m.handle_get_workouts_history(r.user_id, r.query_int("days", 30, maximum=365)),
    ),
    _route(
        "GET", "/progress/summary", "routes.progress",
        lambda m, r: m.handle_get_progress_summary(r.user_id, r.query_int("days", 30, maximum=365)),
    ),
    _route(
        "GET", "/chat/threads/current", "routes.chat",
        lambda m, r: m.handle_get_chat_thread(r.user_id, r.query),
    ),

    # --- Writes -------------------------------------------------------------------
    _route(
        "POST", "/sleep/sessions", "routes.sleep",
        lambda m, r: m.handle_post_sleep_sessions(r.user_id, r.body),
        group=GROUP_WRITE, rate_limit=_WRITE("sleep-write", 60),
        body=(("session", "object"),),
    ),
    _route(
        "POST", "/workouts/logs", "routes.workouts",
        lambda m, r: m.handle_post_workout_log(r.user_id, r.body),
        group=GROUP_WRITE, rate_limit=_WRITE("workout-write", 120),
        body=(("workout", "object"),),
    ),
    _route(
        "POST", "/health/batch", "routes.health",
        lambda m, r: m.handle_post_health_batch(r.user_id, r.body),
        group=GROUP_WRITE, rate_limit=_WRITE("health-batch", 120),
        body=(("metrics", "array"),),
    ),
    # Open Wearables (our own box) -> Forge. No JWT: the request carries a
    # Svix HMAC signature instead, checked before anything is read, and the
    # user comes from a server-written link row, never the body. Throttled at
    # API Gateway (open_wearables.tf). Raw samples are dropped.
    _route(
        "POST", "/integrations/open-wearables/webhook", "routes.open_wearables",
        lambda m, r: m.handle_post_webhook(r.event),
        group=GROUP_WRITE, auth=AUTH_PUBLIC,
    ),
    _route(
        "POST", "/integrations/{provider}/sync", "routes.integrations",
        lambda m, r: m.handle_post_integration_sync(r.user_id, r.params["provider"], r.body),
        group=GROUP_WRITE, rate_limit=_WRITE("integration-sync", 30),
    ),
    # Apple Cycle PDF: presigned PUT/GET only. No Dynamo. No PDF body in Lambda.
    # Deliberately no rate_limit: the limiter keeps a counter row per user, and
    # this route's contract is that using it leaves no trace in the table.
    _route(
        "POST", "/cycle/report-upload", "routes.cycle",
        lambda m, r: m.handle_post_cycle_report_upload(r.user_id, r.body),
        group=GROUP_WRITE,
    ),
    # Stateless Cycle Health predictive model: pure stdlib computation, no
    # DynamoDB writes (not even a rate-limit counter row) so cycle predictions
    # leave no server-side trace.
    _route(
        "POST", "/cycle/predict", "routes.cycle",
        lambda m, r: m.handle_post_cycle_predict(r.user_id, r.body),
        group=GROUP_READ,
    ),
    _route(
        "POST", "/chat/threads/current/messages", "routes.chat",
        lambda m, r: m.handle_post_chat_message(r.user_id, r.body),
        group=GROUP_ARIA, aria_gated=True, rate_limit=_WRITE("chat-write", 120),
    ),

    # --- ARIA: always bound to the authenticated principal -------------------------
    # Authenticated so the multi-model path cannot be used anonymously for cost abuse.
    _route(
        "POST", "/ai/router", "routes.system",
        lambda m, r: m.handle_post_ai_router(r.body),
        group=GROUP_ARIA, aria_gated=True, precheck=_require_bedrock,
    ),
    _route(
        "POST", "/ai/archetype", "routes.aria",
        lambda m, r: m.handle_post_ai_archetype(r.body, user_id=r.user_id),
        group=GROUP_ARIA, aria_gated=True,
    ),
    _route(
        "POST", "/ai/chat", "routes.aria",
        lambda m, r: m.handle_post_ai_chat(r.body, user_id=r.user_id),
        group=GROUP_ARIA, aria_gated=True,
    ),
    _route(
        "POST", "/ai/chat/stream", "routes.aria_stream",
        lambda m, r: m.handle_post_ai_chat_stream(r.body, user_id=r.user_id),
        group=GROUP_ARIA, aria_gated=True,
    ),
    _route(
        "GET", "/ai/voice", "routes.aria",
        lambda m, r: m.handle_get_ai_voice(r.body, user_id=r.user_id, query=r.query),
        group=GROUP_ARIA,
    ),
    _route(
        "PUT", "/ai/voice", "routes.aria",
        lambda m, r: m.handle_put_ai_voice(r.body, user_id=r.user_id),
        group=GROUP_ARIA, rate_limit=_WRITE("voice-write", 60),
    ),
    _route(
        "POST", "/ai/weekly-review", "routes.aria",
        lambda m, r: m.handle_post_ai_weekly_review(r.body, user_id=r.user_id),
        group=GROUP_ARIA, aria_gated=True, rate_limit=_WRITE("weekly-review", 30),
    ),
    _route(
        "POST", "/ai/observe", "routes.biometrics",
        lambda m, r: m.handle_post_observe(r.body, user_id=r.user_id),
        group=GROUP_ARIA, aria_gated=True,
    ),
    _route(
        "POST", "/ai/feedback/reaction", "routes.aria",
        lambda m, r: m.handle_post_feedback_reaction(r.body, user_id=r.user_id),
        group=GROUP_ARIA, aria_gated=True, rate_limit=_WRITE("feedback-write", 240),
    ),
    _route(
        "POST", "/ai/feedback/plan-outcome", "routes.aria",
        lambda m, r: m.handle_post_feedback_plan_outcome(r.body, user_id=r.user_id),
        group=GROUP_ARIA, aria_gated=True, rate_limit=_WRITE("feedback-write", 240),
    ),
    # Offline mode: plan a stretch without signal, then catch up. No model
    # call, no health data — dates, a reason, and rule ids only.
    _route(
        "POST", "/ai/offline-pack", "routes.offline",
        lambda m, r: m.handle_post_offline_pack(r.body, user_id=r.user_id),
        group=GROUP_ARIA, aria_gated=True, rate_limit=_WRITE("offline-pack", 30),
    ),
    _route(
        "POST", "/ai/offline-recap", "routes.offline",
        lambda m, r: m.handle_post_offline_recap(r.body, user_id=r.user_id),
        group=GROUP_ARIA, aria_gated=True, rate_limit=_WRITE("offline-recap", 30),
        body=(("followed", "array"),),
    ),
    _route(
        "POST", "/intelligence/today", "routes.intelligence",
        lambda m, r: m.handle_post_intelligence_today(r.body, r.user_id),
        group=GROUP_ARIA,
    ),
    _route(
        "POST", "/intelligence/workout-cue", "routes.intelligence",
        lambda m, r: m.handle_post_intelligence_workout_cue(r.body, r.user_id),
        group=GROUP_ARIA,
    ),
    _route(
        "POST", "/intelligence/orchestrate", "routes.intelligence",
        lambda m, r: m.handle_post_intelligence_orchestrate(r.body, r.user_id),
        group=GROUP_ARIA,
    ),
    _route(
        "POST", "/sleep/environment-check", "routes.sleep",
        lambda m, r: m.handle_post_sleep_environment_check(r.body, user_id=r.user_id),
        group=GROUP_ARIA, rate_limit=_WRITE("sleep-environment-check", 30),
    ),
    _route(
        "POST", "/workouts/form-check", "routes.form_check",
        lambda m, r: m.handle_post_form_check(r.body, user_id=r.user_id),
        group=GROUP_ARIA, rate_limit=_WRITE("form-check", 60),
    ),
    # Future public base path is /v1/ingest/url. Both names hit this handler
    # so clients can switch without a Terraform change (ANY /{proxy+}).
    _route(
        "POST", "/ingest/url", "routes.ingest",
        lambda m, r: m.handle_post_ingest_url(r.user_id, r.body),
        group=GROUP_ARIA, aliases=("/v1/ingest/url",),
    ),
    _route(
        "POST", "/coach/messages", "routes.coach",
        lambda m, r: m.handle_post_coach_message(r.user_id, r.body),
        group=GROUP_ARIA, aria_gated=True,
    ),
    _route(
        "POST", "/coach/workout-plan", "routes.coach",
        lambda m, r: m.handle_post_coach_workout_plan(r.user_id, r.body),
        group=GROUP_ARIA, aria_gated=True,
    ),
    _route(
        "POST", "/coach/sleep-insight", "routes.coach",
        lambda m, r: m.handle_post_coach_sleep_insight(r.user_id, r.body),
        group=GROUP_ARIA, aria_gated=True,
    ),
    _route(
        "POST", "/coach/progress-review", "routes.coach",
        lambda m, r: m.handle_post_coach_progress_review(r.user_id, r.body),
        group=GROUP_ARIA, aria_gated=True,
    ),
    _route(
        "POST", "/watch/aria/suggest", "routes.watch",
        lambda m, r: m.handle_post_watch_aria_suggest(r.body, r.user_id),
        group=GROUP_ARIA,
    ),
)

# Path prefixes that are gated by the kill switch whether or not a route under
# them exists yet: a new /coach/* or /ai/feedback/* route is paused by default.
ARIA_GATED_PREFIXES: tuple[str, ...] = ("/ai/feedback/", "/coach/")


def _username(event: dict[str, Any]) -> str | None:
    from auth import authenticated_username

    return authenticated_username(event)


def _index() -> tuple[dict[tuple[str, str], Route], tuple[Route, ...]]:
    literal: dict[tuple[str, str], Route] = {}
    templated: list[Route] = []
    for route in ROUTES:
        if route.pattern is not None:
            templated.append(route)
            continue
        for path in (route.path, *route.aliases):
            key = (route.method, path)
            if key in literal:
                raise RuntimeError(f"Duplicate route: {route.method} {path}")
            literal[key] = route
    return literal, tuple(templated)


_LITERAL, _TEMPLATED = _index()


def match(method: str, path: str) -> tuple[Route | None, dict[str, str]]:
    """The route for a request and its path parameters, or ``(None, {})``."""
    route = _LITERAL.get((method, path))
    if route is not None:
        return route, {}
    for candidate in _TEMPLATED:
        if candidate.method != method:
            continue
        found = candidate.pattern.fullmatch(path) if candidate.pattern else None
        if found:
            return candidate, dict(found.groupdict())
    return None, {}


def is_aria_gated(method: str, path: str) -> bool:
    route, _ = match(method, path)
    if route is not None and route.aria_gated:
        return True
    return path.startswith(ARIA_GATED_PREFIXES)
