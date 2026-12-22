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

[The Philosophy](#the-philosophy) · [Meet ARIA](#meet-aria) · [The Forge Experience](#the-forge-experience) · [Privacy by Design](#privacy-by-design) · [For Developers](#for-developers)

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

ARIA isn’t a chatbot bolted onto a dashboard — she’s the connective tissue of Forge. Represented by the living **ARIA Nest** mark across iPhone, Apple Watch, and Lock Screen surfaces, she speaks like a thoughtful coach: concise, grounded, and personal.

- **Morning Call & Briefings** — Translates overnight HRV, resting heart rate, and sleep stages into a focused daily plan.
- **Voice & Chat with Memory** — Talk or type anytime; ARIA connects how Tuesday’s late dinner or heavy session affects Thursday’s recovery.
- **Clear Boundaries** — ARIA is a lifestyle coach, never a doctor. She does not diagnose, treat, or prescribe, and immediately surfaces Emergency SOS, 988, or 911 when crisis or medical red flags appear.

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
- **Two Views for Women** — Switch seamlessly between a simplified **AI-Powered View** (plain-language daily guidance from ARIA) and a full **Clinical View** (cycle phase physiology, predictions, and symptom patterns).
- **Consent-Gated Partner Sharing** — Men in relationships can view shared cycle context *only* when explicitly shared by their partner, helping them show up with better awareness and support.

### 5. Progress, Nutrition & Daily Lifestyle
Track long-term momentum with interactive **trend charts**, period-over-period deltas, consistency heatmaps, and personal records. Stay on top of fuel with concentric **Macro Rings**, a real-time **caloric split bar** (Protein / Carbs / Fats), hydration logging, and habit streaks.

### 6. Home Screen, Lock Screen & Live Activities
Stay in flow without opening the app. Forge ships with **Home & Lock Screen Widgets** (Today, Readiness, Sleep, Hydration, Cycle Phase, Support Glance) and **Live Activities** for active workouts, sleep wind-down, and fertile-window tracking.

---

## Privacy by Design

Your health story belongs to you.

- **On-Device First** — HealthKit samples, bedroom/form-check photos, and cycle logs stay on your iPhone.
- **Minimal Cloud Footprint** — When optional cloud coaching is enabled, only computed summary facts (e.g., sleep band, readiness band, equipment) are shared — never raw medical records.
- **Explicit Consent** — Partner cycle visibility is opt-in, revocable anytime, and strictly enforced end-to-end.
- **Public Privacy Policy** — [`docs/privacy.html`](docs/privacy.html)

---

## Product Status

Forge is an **active indie product** built for iPhone (**iOS 26+**) and Apple Watch (**watchOS 26+**). It is not yet on the App Store or public TestFlight; early testers run local Xcode builds. ARIA’s coaching works deterministically on-device by default, with optional cloud AI via Amazon Bedrock.

---

## For Developers

<details>
<summary>Architecture, Xcode setup, backend, SimRunner, and CI</summary>

<br>

[![iOS](https://img.shields.io/badge/iOS-26%2B-black?logo=apple&logoColor=white)](https://developer.apple.com/ios/)
[![watchOS](https://img.shields.io/badge/watchOS-26%2B-black?logo=apple&logoColor=white)](https://developer.apple.com/watchos/)
[![Python](https://img.shields.io/badge/Python-3.10%2B-blue?logo=python&logoColor=white)](https://python.org)
[![License](https://img.shields.io/badge/License-Proprietary-red)](LICENSE.md)

### Architecture

```
forge/
├── ForgeSwift/                 # iOS + watchOS (SwiftUI) — the product
│   ├── ForgeSwift/             # Phone app (Swift Charts, MusicKit, HealthKit)
│   ├── ForgeCore/              # Shared Swift package (design tokens, HealthKit, on-device coaching)
│   ├── ForgeWatch/             # watchOS companion
│   ├── ForgeWidgetExtension/   # Home / Lock Screen widgets
│   ├── ForgeMessagesExtension/ # iMessage invite flow
│   └── LiveActivities/         # Workout, Sleep & Cycle Live Activities
├── backend/                    # Shared Python backend (local + AWS)
│   ├── infra/lambda/           # Live handlers, predictive cycle engine, ARIA services
│   ├── infra/*.tf              # Terraform
│   ├── ai/simrunner/           # Offline ARIA evaluation
│   └── dev_server.py           # Local API
├── shared/                     # Cross-client contracts + brand assets
└── .github/workflows/          # CI
```

`ForgeCore`’s package floor is iOS 18 / watchOS 11 so `swift test` can run on CI; day-to-day development uses the iOS 27 SDK with availability checks. Deeper docs: [`FORGE_ARIA_BUILD_PLAN.md`](FORGE_ARIA_BUILD_PLAN.md), [`backend/ai/simrunner/README.md`](backend/ai/simrunner/README.md).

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
