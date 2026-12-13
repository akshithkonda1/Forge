# ARIA offline mode

ARIA keeps working without signal. The cloud brain (Python, Claude and Grok)
plans ahead; the phone follows the plan; the cloud catches up afterwards.

## Where ARIA thinks

Settings → Lead coach → **Where ARIA thinks**:

| Choice | Behaviour |
|---|---|
| **Auto** (default) | Cloud when there's signal, this phone when there isn't |
| **On this phone** | Always this phone |
| **Cloud** | Cloud whenever it can be reached; this phone when it can't |

One resolver decides (`AriaRunResolver`, ForgeCore), in this order:

1. No live backend in this build (`FORGEAWSLive` off or a loopback API) → this phone. This is today's offline TestFlight build, unchanged.
2. **On this phone** chosen → this phone.
3. A planned offline window covers today → this phone, following the pack.
4. No signal → this phone.
5. Otherwise → cloud.

Switching is automatic and immediate. `AriaConnectivity` (NWPathMonitor)
re-resolves the mode the moment signal comes or goes. If a cloud request fails
in transport mid-turn, the phone answers that turn, says it's offline, and
treats the network as down for 60 seconds so the next turns don't wait on it
either. `/ai/chat` times out at 20 seconds instead of 60.

**Safety is unchanged and always on this phone**: `AriaSafetyTriage` runs
before every turn in every mode, before any offline handling.

## Planning a stretch offline

In chat: *"Run locally January 7th to the 10th, I'm camping at Yosemite."*

1. ARIA repeats it back: "Offline Jan 7 to Jan 10, camping at Yosemite. Sound right?"
2. On yes, the phone calls `POST /ai/offline-pack` while it still has signal.
   Python plans every day: the session for that weekday, then ordered
   if-then rules (under 6 hours of sleep → easy day; readiness under 50 → easy
   day; otherwise as planned). The reason becomes a short-term memory that
   expires two days after the window (only with Remember me on).
3. During the window the phone checks this morning's readings against the
   day's rules, first match wins, and leads its reply with the step. The
   readings never leave the phone.
4. When the window ends ("I'm back", **End offline stretch now** in Settings,
   or the date passes), the next cloud turn sends `POST /ai/offline-recap`:
   the rule id picked each day and the number of chats on the phone. That
   becomes a memory note, so the cloud brain knows what happened.

**Mentioning a trip is enough.** "I'm going out of town for 4 days" (no word
about signal) gets a question back: "Will you be off the grid or without
signal at any point from Dec 12 to Dec 15?" *Yes / the whole trip* proposes
those days; *some days* asks which; dates in the answer become the window;
*no* leaves ARIA online (and it still switches to the phone on its own if
signal drops). It only asks about a trip still to come ("I went hiking
yesterday" is left alone), and a message that already says offline skips the
question and goes straight to the proposal. Day counts work too: "for 4
days", "a week", "this weekend", starting today or tomorrow.

Unplanned loss needs none of this: with no window set, the phone switches
the moment signal drops.

Windows: at most 14 days, starting within 60 days. The phone checks the same
limits before proposing.

## One rule evaluator, two languages

`aria_core/offline_pack.pick_rule` (Python) and
`AriaOfflinePackEvaluator.pickRule` (Swift) must agree.
`shared/offline-pack-cases.json` holds the cases; both
`backend/tests/test_offline_pack.py` and `ForgeCoreTests/AriaOfflinePackTests`
assert every row. Change the cases, both sides change. Android should run
the same file.

## Files

| Where | What |
|---|---|
| `backend/infra/lambda/aria_core/offline_pack.py` | Window rules, pack builder, reference evaluator, memory lines |
| `backend/infra/lambda/routes/offline.py` | `POST /ai/offline-pack`, `POST /ai/offline-recap` |
| `shared/api-contracts.ts` | Request and pack types |
| `ForgeCore/.../Intelligence/AriaOfflineMode.swift` | Preference, resolver, window, pack, evaluator, chat parsing, copy, store, connectivity |
| `ForgeSwift/Services/AriaOperatingMode.swift` | Release builds resolve through `AriaRunResolver` |
| `ForgeSwift/Services/AriaService.swift` | Chat flow, pack fetch, recap, offline lead line, 20 s chat timeout |
| `ForgeSwift/SettingsPageView.swift` | The Settings block |

## Not in this change

- No on-device machine-learning model. The phone follows Python's plan with
  deterministic rules.
- The other on-device coaching modules are not yet checked against their
  Python twins with shared cases.
