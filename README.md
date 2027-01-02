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

### Your body’s signals, translated into one calm daily plan.

**Forge** brings sleep, readiness, training, nutrition, cycle health, and daily habits into a single iPhone and Apple Watch experience — guided by **ARIA**, an AI lifestyle coach who remembers your baseline and adapts with you.

[The Philosophy](#the-philosophy) · [Meet ARIA](#meet-aria) · [The Forge Experience](#the-forge-experience) · [Privacy by Design](#privacy-by-design) · [Engineering & Architecture](#engineering--architecture)

</div>

---

## The Philosophy

Most health apps give you numbers without context. Sleep lives in one app, workouts in another, nutrition in a third, and how you actually feel isn’t captured anywhere. You end up staring at disconnected charts trying to guess what to do today.

**Forge turns raw biometrics into clarity.** By reading your own 30-day physiological baseline — not population averages — Forge shows you *why* you feel the way you do each morning and gives you one clear, realistic move forward.

| Traditional Trackers | Forge |
| --- | --- |
| Fragmented tabs for sleep, workouts, and food | **One unified daily picture** across iPhone, Watch, and Widgets |
| Generic scores compared to "average" users | **Personal baseline intelligence** tuned to your HRV, RHR, and sleep |
| Stateless chatbots that forget yesterday | **ARIA** — a coach who remembers patterns across weeks |
| Rigid plans that ignore bad sleep or high stress | **Adaptive training & recovery** that flexes with your life |

---

## Meet ARIA

ARIA isn’t a chatbot bolted onto a dashboard — it’s the connective tissue of Forge. Represented by the living **ARIA Nest** mark across iPhone, Apple Watch, and Lock Screen surfaces, she speaks like a thoughtful coach: concise, grounded, and personal.

- **Morning Call & Briefings** — Translates overnight HRV, resting heart rate, and sleep stages into a focused daily plan.
- **Voice & Chat with Memory** — Talk or type anytime; ARIA connects how Tuesday’s late dinner or heavy session affects Thursday’s recovery.
- **Clear Boundaries** — ARIA is a lifestyle coach, never a doctor. She does not diagnose, treat, or prescribe. When crisis language, Apple Watch cardiac alerts (`highHeartRateEvent`, `lowHeartRateEvent`, `irregularHeartRhythmEvent`, AFib/ECG), or confirmed live workout HR emergencies appear, ARIA stops coaching and starts a 30-second check-in on iPhone and Apple Watch with strong repeating haptics. **I'm OK — Cancel** stops the countdown. **Call 911** or an unanswered countdown opens the 911 dialer; iPhone and watchOS still ask you to confirm. Forge never silently auto-dials 911.

---

## The Forge Experience

### 1. Readiness & Biometric Telemetry
Start every morning with a calm **Readiness Ring** backed by proportional contributor bars (**Sleep**, **Recovery**, **Stress/Load**) and live **HRV** and **Resting HR** telemetry. Tap any contributor to see exactly what shifted relative to your personal baseline.

### 2. Sleep & Mindfulness
Forge calibrates across Apple Health and connected wearables over your first **2 days** to model your sleep architecture (REM, Deep, Core, Awake) and recovery debt. Wind down with **Apple Music** library integration and a **29-track stereo procedural Sound Library** crafted for focus, breathwork, and deep rest.

### 3. Adaptive Training & Apple Watch
Sessions are written around how you slept, what gear you have, and how much load you’re carrying. On **Apple Watch**, an instrument-grade **24-tick Readiness Ring**, **Activity Bento Grid**, **Breathing Orb**, and live **Watch ↔ iPhone stream monitor** keep coaching on your wrist without pulling out your phone.

### 4. Cycle Health — Personal & Partner-Ready
Designed to be both deeply insightful and strictly private:
- **Two Views for Women** — Switch seamlessly between a simplified **AI-Powered View** (plain-language daily guidance from ARIA) and a full **Clinical View** (cycle phase physiology, predictions, and symptom patterns for people who are more interested in the clinical context).
- **Consent-Gated Partner Sharing** — Men in relationships can view shared cycle context *only* when explicitly shared by their partner, helping them show up with better awareness and support.

### 5. Progress, Nutrition & Daily Lifestyle
Track long-term momentum with interactive **trend charts**, period-over-period deltas, consistency heatmaps, and personal records. Stay on top of fuel with concentric **Macro Rings**, a real-time **caloric split bar** (Protein / Carbs / Fats), hydration logging, and habit streaks.

### 6. Home Screen, Lock Screen & Live Activities
Stay in flow without opening the app. Forge ships with **Home & Lock Screen Widgets** (Today, Readiness, Sleep, Hydration, Cycle Phase, Support Glance) and **Live Activities** for active workouts, sleep wind-down, and fertile-window tracking.

---

## Privacy by Design

Your health story belongs to you.

- **On-Device First** — HealthKit samples, bedroom/form-check photos, and cycle logs stay on your iPhone.
- **Minimal Cloud Footprint** — Whencloud coaching is enabled, only computed summary facts (e.g., sleep band, readiness band, equipment) are shared, nothing medical or clinical.
- **Explicit Consent** — Partner cycle visibility is opt-in, revocable anytime, and strictly enforced end-to-end.
- **Public Privacy Policy** — [`docs/privacy.html`](docs/privacy.html)

---

## Product Status

Forge is an **active indie product** built for iPhone (**iOS 26+**) and Apple Watch (**watchOS 26+**). About **80% of the app is self-developed**, while the **backend and cloud infrastructure were architected in-house with AI assistance** as an engineering force multiplier and for internal performance gains on both front and backends. 

Forge is not yet on the App Store or public TestFlight; early testers can run local Xcode builds. ARIA’s coaching works using Amazon Bedrock, with all data being on-device. ARIA scans through recent data and only uses what's needed under the principle of least privilege methods.

---

## Engineering & Architecture

<details open>
<summary>Architecture, technical highlights, Xcode setup, backend, SimRunner, and CI</summary>

<br>

[![iOS](https://img.shields.io/badge/iOS-26%2B-black?logo=apple&logoColor=white)](https://developer.apple.com/ios/)
[![watchOS](https://img.shields.io/badge/watchOS-26%2B-black?logo=apple&logoColor=white)](https://developer.apple.com/watchos/)
[![Python](https://img.shields.io/badge/Python-3.10%2B-blue?logo=python&logoColor=white)](https://python.org)
[![Terraform](https://img.shields.io/badge/IaC-Terraform-7B42BC?logo=terraform&logoColor=white)](backend/infra)
[![License](https://img.shields.io/badge/License-Proprietary-red)](LICENSE.md)

### Architecture

```
forge/
├── ForgeSwift/                 # iOS + watchOS (SwiftUI) — the product
│   ├── ForgeSwift/             # Phone app (Swift Charts, MusicKit, HealthKit)
│   ├── ForgeCore/              # Shared Swift package (design tokens, HealthKit, safety triage)
│   ├── ForgeWatch/             # watchOS companion
│   ├── ForgeWidgetExtension/   # Home / Lock Screen widgets
│   ├── ForgeMessagesExtension/ # iMessage invite flow
│   ├── LiveActivities/         # Workout, Sleep & Cycle Live Activities
│   ├── AriaKokoroRuntime/      # On-device neural TTS runtime (Kokoro CoreML / MLX)
│   └── Scripts/launch-gate/    # Simulator launch-stability & performance harness
├── backend/                    # Shared Python backend (local + AWS Lambda)
│   ├── infra/lambda/aria_core/ # Deterministic ARIA engine, biometrics, fusion, online learner
│   ├── infra/lambda/services/  # Two-tier memory, feedback loop, privacy & health-leak guards
│   ├── infra/lambda/ai_router.py # Complexity ladder + Claude/Grok Bedrock ensemble router
│   ├── infra/*.tf              # AWS Terraform stack (HTTP API, Cognito, DynamoDB, S3, Alarms)
│   ├── ai/simrunner/           # Offline 26-persona ARIA evaluation & regression gate
│   └── dev_server.py           # Local API
├── shared/                     # Cross-client contracts, safety corpus & design tokens
└── .github/workflows/          # 17 CI workflows (Swift, Launch Stability, Backend, SimRunner, Security)
```

`ForgeCore`’s package floor is iOS 18 / watchOS 11 so `swift test` can run on CI; day-to-day development uses the iOS 27 SDK with availability checks. Deeper docs: [`FORGE_ARIA_BUILD_PLAN.md`](FORGE_ARIA_BUILD_PLAN.md), [`backend/ARIA_INTELLIGENCE_PLAN.md`](backend/ARIA_INTELLIGENCE_PLAN.md), [`backend/ai/simrunner/README.md`](backend/ai/simrunner/README.md), [`SECURITY.md`](SECURITY.md).

### Technical Highlights

- **Deterministic-First Hybrid AI (`aria_core/`, `ai_router.py`):** Typed HealthKit/wearable ingestion (`biometrics/`), turn fusion (`fusion.py`), deterministic safety triage (`guidance.py`: coach / first aid / emergency 911–988 / refer-out), and online learning (`contextual_learner.py` Dirichlet-multinomial posteriors + TD(0) Q-table, `predictive.py`) run locally with zero network dependency. Opt-in AWS Bedrock (`ARIA_BEDROCK_ENABLED`) adds a Claude Sonnet/Opus + Grok complexity ladder with `_validate_model_numbers()` hallucination guarding.
- **Two-Tier Memory & Feedback Loop (`services/aria_context.py`, `services/feedback.py`):** Separates durable long-term `UserContext` from TTL-scoped short-term `MemoryItem`s in DynamoDB, with recurring-observation graduation, contradiction resolution, and reaction/workout-outcome learning.
- **Offline 26-Persona Evaluation Harness (`backend/ai/simrunner/`):** Scores 26 personas across 5 difficulty tiers on 6 dimensions (`context_utilization`, `directional_correctness`, `chronotype_alignment`, `actionability`, `epistemic_honesty`, `tone_compliance`) plus medical-boundary enforcement, determinism checks, and consolidated `_failures.log` reporting.
- **CI, Security & Launch Stability (`.github/workflows/`):** 17 workflows including adaptive simulator **Launch Stability** (first-frame render time, main-thread hang sampling, memory/CPU budgets, entitlements), **Swift CI**, **Backend CI**, **SimRunner Gate**, **Terraform/Checkov/tflint**, **CodeQL** (Swift, Python, Actions), **Gitleaks**, **Semgrep**, and **Health-Leak Gates**.

### Getting Started

**Prerequisites:** Xcode (iOS 26+ simulator/device) · Python 3.10+ · optional AWS CLI & Terraform

```bash
git clone https://github.com/akshithkonda1/Forge.git
cd Forge
open ForgeSwift/ForgeSwift.xcodeproj
```

1. Select the **ForgeSwift** scheme (not `ForgeSwiftTests`, Widgets, or Messages).
2. Pick an iPhone simulator or device and press **Run (⌘R)**. Use **ForgeCompanion** to auto-launch the Watch simulator, or **ForgeWatch** for Watch standalone.
3. Grant Apple Health permissions and explore **Home → ARIA → Sleep → Train**.

If ⌘R crashes the Simulator host process (`DeviceHub` on Xcode 27), see [`ForgeSwift/SIMULATORS.md`](ForgeSwift/SIMULATORS.md#devicehub-xcode-27) for recovery.

### Backend, Predictive Engine & SimRunner

```bash
# Local API at http://127.0.0.1:3001
python backend/dev_server.py

# Offline ARIA evaluation & CI gate
python -m backend.ai.simrunner --all
SIMRUNNER_TODAY=2026-01-15 python -m backend.ai.simrunner --all --gate

# Repo hygiene & unit test suite
python3 -m unittest discover -s scripts -p "test_*.py"
```

### Contributing & License

Forge is source-available, not open-source. See [`LICENSE.md`](LICENSE.md).

</details>

---

<div align="center">

Built for people who take their health seriously — and want a coach, not another dashboard.

*Forge yourself.*

<sup>ARIA is your lifestyle coach (sometimes expanded in code as Adaptive Recovery Interactive Assistant).</sup>

</div>
