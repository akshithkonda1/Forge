<div align="center">

```
███████╗ ██████╗ ██████╗  ██████╗ ███████╗
██╔════╝██╔═══██╗██╔══██╗██╔════╝ ██╔════╝
█████╗  ██║   ██║██████╔╝██║  ███╗█████╗
██╔══╝  ██║   ██║██╔══██╗██║   ██║██╔══╝
██║     ╚██████╔╝██║  ██║╚██████╔╝███████╗
╚═╝      ╚═════╝ ╚═╝  ╚═╝ ╚═════╝ ╚══════╝
```

# Forge

**Your sleep, workouts, and how you feel — in one place. With a coach who remembers you.**

An iOS health + lifestyle app. Built around **ARIA**, your AI lifestyle coach.

[What is Forge?](#what-is-forge) · [Meet ARIA](#meet-aria) · [What you can do today](#what-you-can-do-today) · [Where we are](#where-we-are) · [For developers](#for-developers)

</div>

---

## What is Forge?

Most health apps leave you with pieces. Sleep in one place. Workouts in another. How you actually felt — if you wrote it down at all — somewhere else. The numbers exist. The story doesn’t.

**Forge pulls that picture together** from Apple Health and your phone. One home. One coach. Your baseline, not someone else’s average.

## Meet ARIA

ARIA is the heart of Forge. She’s an **AI lifestyle coach** — a companion who notices patterns in your life and helps you keep habits. She talks like a coach: short, structured, human. She remembers you over time, not just the last message. She is not a chatbot bolted onto a dashboard.

She might catch that your sleep is sliding, that training is stacking up, or that a habit you care about keeps getting crowded out. Then she helps you do something small about it.

She is a **lifestyle coach, never a doctor**. She does not diagnose, treat, cure, or prescribe. If something looks like a real emergency, she hands you to your phone — Emergency SOS, 988 or 911 if you’re in crisis.

## What you can do today

On iPhone & Apple Watch:

- **Home** — today’s readiness ring, biometric telemetry (HRV, resting HR, sleep & load contributors), morning action call, and a short briefing from ARIA
- **Talk with ARIA** — chat or voice via the interactive **ARIA Nest** mark; she remembers context across days
- **Sleep & Mindfulness** — 2-day multi-source calibration (Apple Health & connected wearables), stage architecture, Apple Music library integration, and a 29-track stereo procedural Sound Library
- **Workouts** — adaptive sessions on iPhone or Apple Watch, with live heart-rate zones, rest timer, and recap
- **Progress** — interactive trend charts, period-over-period deltas, consistency heatmap, and personal records
- **Lifestyle & Nutrition** — concentric macro rings with caloric split, hydration, habits, and how you feel — not just charts
- **Cycle Health** — optional, private on-device; Python predictive modeling, dual women’s views (**AI-Powered** & **Clinical**), and strict consent-gated partner sharing
- **Watch, Widgets & Live Activities** — instrument-grade 24-tick Readiness Ring, Watch↔iPhone live stream monitor, Home/Lock Screen widgets, and Workout / Sleep / Cycle Live Activities

| Scattered apps | Forge |
| --- | --- |
| Sleep here, workouts there, “how I feel” in notes | One home for the whole picture |
| Charts and scores | A coach who notices patterns |
| Starts over every chat | Remembers you over time |
| Advice for a generic person | Tuned to *your* life |

## Where we are

Forge is a **strong local iOS app in active development**. The phone experience is the real product.

It is **not on the App Store**, and there is **no public TestFlight** yet. Friends and testers need a local build.

The backend can run on your machine. ARIA’s coaching has a **local path that always works**; cloud AI is optional when you want richer replies.

This is a solo indie project. I’m still building it. Real software — not a landing-page mock, and not a shipped consumer product yet.

---

# For developers

[![iOS](https://img.shields.io/badge/iOS-26%2B-black?logo=apple&logoColor=white)](https://developer.apple.com/ios/)
[![watchOS](https://img.shields.io/badge/watchOS-26%2B-black?logo=apple&logoColor=white)](https://developer.apple.com/watchos/)
[![Python](https://img.shields.io/badge/Python-3.10%2B-blue?logo=python&logoColor=white)](https://python.org)
[![License](https://img.shields.io/badge/License-Proprietary-red)](LICENSE.md)

iOS is canonical. The Xcode project installs on **iOS 26** and **watchOS 26**. Day-to-day development uses the iOS 27 SDK, and iOS 27-only APIs sit behind availability checks. `ForgeCore`’s package floor is iOS 18 / watchOS 11 so `swift test` can run on CI. There is no web client: the iPhone app talks to a shared Python backend, which a future Android app will share. Deeper plans: [`FORGE_ARIA_BUILD_PLAN.md`](FORGE_ARIA_BUILD_PLAN.md), [`backend/ai/simrunner/README.md`](backend/ai/simrunner/README.md).

### Architecture

```
forge/
├── ForgeSwift/                 # iOS + watchOS (SwiftUI) — the product
│   ├── ForgeSwift/             # Phone app
│   ├── ForgeCore/              # Shared Swift package (design, HealthKit helpers, on-device coaching)
│   ├── ForgeWatch/             # watchOS companion
│   ├── ForgeWidgetExtension/   # Home / Lock Screen widgets
│   ├── ForgeMessagesExtension/ # iMessage invite flow
│   └── LiveActivities/         # Workout + cycle Live Activities
├── backend/                    # Shared Python backend (local + AWS)
│   ├── infra/lambda/           # Live handlers and ARIA services
│   ├── infra/*.tf              # Terraform
│   ├── ai/simrunner/           # Offline ARIA evaluation
│   └── dev_server.py           # Local API
├── shared/                     # Cross-client contracts + brand assets
└── .github/workflows/          # CI
```

One backend, native-first on iPhone (Apple Health, MusicKit, WidgetKit, ActivityKit, Swift Charts). Predictive cycle modeling runs via Python (`backend/infra/lambda/aria_core/predictive.py`). AI coaching is deterministic by default; Amazon Bedrock is an opt-in overlay (`ARIA_BEDROCK_ENABLED`) and falls back if the cloud path fails. A guidance layer bands replies before they reach a person — coach, first aid, emergency, or refer-out — and never claims medical authority.

### Getting started

**Prerequisites:** Xcode with an iOS 26 or newer simulator or device (the iOS 27 SDK is what local development uses) · Python 3.10+ · optional AWS CLI, Terraform, and Bedrock for cloud AI

```bash
git clone https://github.com/akshithkonda1/Forge.git
cd Forge
```

**iOS (start here)**

```bash
open ForgeSwift/ForgeSwift.xcodeproj
```

Scheme menu → **ForgeSwift** (not `ForgeSwiftTests`, Widgets, or Messages — those put Xcode in test/extension host mode). Pick an iPhone simulator or device, then **Run (⌘R)**. That launches the app. Use **⌘U** only when you want unit tests. Scheme **ForgeCompanion** also auto-launches the Watch sim; **ForgeWatch** runs the watch app alone. Grant Apple Health permissions, then Home → ARIA → Sleep → Workout.

If ⌘R crashes the Simulator itself (DeviceHub, on Xcode 27) instead of launching the app, that's an Apple host-process crash, not a Forge bug — see [`ForgeSwift/SIMULATORS.md`](ForgeSwift/SIMULATORS.md#devicehub-xcode-27) for the two-command recovery.

**Backend & SimRunner**

```bash
python backend/dev_server.py
# local API at http://127.0.0.1:3001

# Offline ARIA evaluation (no API keys)
python -m backend.ai.simrunner --all
# The gate compares against baselines recorded on a fixed date; CI pins the same one.
SIMRUNNER_TODAY=2026-01-15 python -m backend.ai.simrunner --all --gate
```

(`python -m backend.simrunner` still works as a compat alias.) Full options: [`backend/ai/simrunner/README.md`](backend/ai/simrunner/README.md).

**Infrastructure** (optional)

```bash
cd backend/infra
terraform init
terraform plan
```

Health samples stay on the phone. Optional cloud coaching, when you turn it on, gets computed facts only — sleep band, readiness band, gym, and whether a safety rule changed the plan. Bedroom photos and form-check photos stay on the phone. Don’t commit keys. The public privacy page is [`docs/privacy.html`](docs/privacy.html).

### CI

Main workflows: Swift, backend, SimRunner (ship/hold), Terraform, IAM policy checks, security, and repo hygiene (`scripts/check-*.py`, `python3 -m unittest discover -s scripts -p "test_*.py"`). For AI changes, run `python -m backend.ai.simrunner --all --gate` locally.

### Contributing

Forge is source-available, not open-source (see [License](#license)). Changes land as branches on this repo from people who already have access — not public forks.

1. Branch off `main`
2. Change + tests where they fit
3. Run the relevant CI locally
4. Open a PR with a clear description

Useful starting points: iOS polish, SimRunner coverage, backend normalization, docs and tests. Style and depth live in `ForgeSwift/` and `backend/ai/simrunner/`.

### License

Forge is a proprietary product. See [`LICENSE.md`](LICENSE.md). The work can inspire original projects. It is not a kit to rebrand or copy. Imitations are not encouraged.

### Acknowledgments

Apple (Health, SwiftUI) · Anthropic and xAI via Bedrock for optional cloud coaching · the open health and fitness data community.

---

<div align="center">

Built for people who take their health seriously — and want a coach, not another dashboard.

*Forge yourself.*

<sup>In the codebase, ARIA is sometimes expanded as Adaptive Recovery Interactive Assistant. In the product, she’s just ARIA — your lifestyle coach.</sup>

</div>
