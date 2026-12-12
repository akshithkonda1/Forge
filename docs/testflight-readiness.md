# TestFlight readiness gap audit

**Issue:** [#364](https://github.com/akshithkonda1/Forge/issues/364) — WS2 iOS TestFlight-ready build with premium Oura/Whoop-grade UI  
**Branch / PR:** this document ships with the Home premium design pass (draft only)  
**Audited tip:** `main` at `7f69323` (plus this branch)  
**Coordinate with:** open draft [#360](https://github.com/akshithkonda1/Forge/pull/360) (Akshith’s TestFlight draft). Do not restage that PR’s files.

Locks this audit respects: procedural Nest brand (`AriaNest*`); ring-field only for Home readiness data; no PNG brand mark; friend-coach tone (never “recovery week” / “recovery-first”); Dummy ARIA remains the shipped default; no live Bedrock.

---

## How to read this

Items are ranked **TestFlight blockers first**, then **quality**. A blocker is something that stops an external TestFlight build, App Review, or install. Quality items can ship internally but will not feel Oura/Whoop-grade.

Status key: **BLOCKER** · **FLAG (Akshith)** · **QUALITY** · **CLEAN** · **OWNED BY #360**

---

## 1. TestFlight blockers

| # | Item | Status | Owner | Notes |
|---|------|--------|-------|-------|
| B1 | Hosted privacy-policy URL | **FLAG (Akshith)** | This branch | Settings opens the policy on the iPhone. The public page is `docs/privacy.html`, also served by the web app at `/privacy`. `ForgeLegalConfig.privacyPolicyURLString` is `https://akshithkonda1.github.io/Forge/privacy.html`. That URL resolves after the Privacy page workflow is the GitHub Pages source. |
| B2 | iOS / watchOS deployment target | **CLEAN** | Project | `IPHONEOS_DEPLOYMENT_TARGET` and `WATCHOS_DEPLOYMENT_TARGET` are `26.0`. The iOS 27 SDK is what local development uses. iOS 27-only APIs are availability-checked. |
| B3 | `NSAppleMusicUsageDescription` placeholder | **CLEAN** | #360 | The placeholder is gone. Both app configs say “Forge uses Apple Music so you can play and control your music during workouts.” |
| B4 | Push entitlement is `development` | **BLOCKER** (if remote notifications are used) | Signing | `ForgeSwift.entitlements` sets `aps-environment` = `development` so local debug push still works. Cycle CloudKit share wake-ups need **production** on a TestFlight IPA. `scripts/archive-forge.sh` checks the exported app and exits 1 when the entitlement is still `development`. |
| B5 | No `ExportOptions.plist` / archive pipeline | **CLEAN** | This PR | `ForgeSwift/ExportOptions.plist` uses `method` `app-store-connect`, team `L85K85Q7MB`, automatic signing. `scripts/archive-forge.sh` archives scheme `ForgeSwift` and exports the IPA. Confirm the App Store Connect app record before the first upload. |
| B6 | `main` CI is red for inherited reasons | **CLEAN** | #360 | `PromptGuardTests.swift` is in the ForgeCore test sources. The old missing-file failure is gone. Launch stability on `main` is a separate gate. |
| B7 | #360 rebase / merge | **CLEAN** | #360 | Merged 29 Sep 2026. |

### Not blockers (confirmed clean)

| Item | Status | Evidence |
|------|--------|----------|
| Shipped API host | **CLEAN** | `Info-Add.plist` `FORGEAPIBaseURL` is empty. No `127.0.0.1` / `localhost` in the committed ship plist. Loopback exists only as `ForgeAuthConfig.defaultLocalAPI` (dev default), guards, tests, and `scripts/generate_client_config.py`. |
| Dummy ARIA default | **CLEAN** | `FORGEEnvironment` = `dummy`. Empty Cognito ids. `AriaService` routes to `AriaDummyOrchestrator`. Bedrock stays off. Matches the Dummy ship-gate. |
| Privacy manifests | **CLEAN** (structure) | `PrivacyInfo.xcprivacy` present on iPhone, Watch, Widget, Messages. Tracking `false`. UserDefaults reasons declared. Collected types: Health, Fitness, Email, UserID, OtherUserContent (iPhone); Health/Fitness/UserID (Watch); none (Widget). |
| Health / camera / mic / speech / calendar / location usage strings | **CLEAN** (copy quality) | First-person, specific, on-device promises. Duplicated in `Info-Add.plist` and `INFOPLIST_KEY_*` so a missing merge cannot ship a blank string. Watch also has motion + always-location. Contacts is picker-only (`CNContactPickerViewController`): no `NSContactsUsageDescription`, no permission prompt, only tapped contacts. |
| Clinical records usage | **CLEAN** (declared) | Share + usage strings exist; tests lock them. App Review will still read them — keep the “names and dates only / nothing leaves this iPhone” promise honest. |
| Localhost in Release | **CLEAN** | `ForgeAuthTests` asserts production config must not contain loopback. Generator `--check` refuses dummy-offline loopback. |

---

## 2. Quality gaps (after the build can install)

Ranked by user-visible impact on a TestFlight first session.

| # | Item | Status | Surface | Notes |
|---|------|--------|---------|-------|
| Q1 | Home readiness hierarchy | **Landed** | Home | Phone Home hero is `AriaRingFieldHero`: five ellipses from `AriaRingFieldGeometry` at `HomeMetrics.heroFieldSize` (≥90). Score sits in the well; band word under the field. Vitals are rows. Today's progress is tracks under the field, not a second hero ring. Nest stays the brand mark. |
| Q2 | Home trend chart | **This PR** | Home | `HomeTrendSection` hid Swift Charts behind expand and showed “Not enough data” with no coach empty state. Now always-on sparkline + expand, average rule, loading/empty, VoiceOver summary. Same sleep-score mapping (3+ nights, clamp 30–100). |
| Q3 | Typography / spacing / Dynamic Type | **This PR (Home)** | Home | Home used mixed `.system(size:)` literals. `FDS.TypeScale` and `ForgeTypography` do not scale. This PR adds `FDS.TypeScale.Dynamic` + `HomeType` and applies them on Home. Other tabs still use fixed sizes. |
| Q4 | Reduce Motion on Home entrance / charts / streaks | **This PR** | Home | Aurora, ring, and vitals already froze. `homeEntrance`, streak-cell stagger, and chart grow-from-zero did not. They do now. |
| Q5 | VoiceOver on Home | **This PR** | Home | Header / CTA / vitals were partial. Field, trend, agenda rows, win card, and secondary actions now have labels/hints. |
| Q6 | “Recovery-first” Home copy | **This PR** | Home | `HomePrimaryAction` said “Recovery-first day…”. Banned by lock. Now friend-coach “Easy session” / “Keep today light.” Enum case `recoveryDay` is internal only. |
| Q7 | Sleep tab polish | **Landed (night hero)** | Sleep | Day leads with last night: score when calibrated, duration, and a stage ribbon (share of time, not a fake bout order). Empty and loading stay on the day tab. Hold-to-dismiss fill snaps under Reduce Motion. Bout-level timeline still waits on `SleepResearchHook.timeline`. |
| Q8 | Train tab polish | **Landed (chrome)** | Train | Idle intensity uses `TrainIntensityChrome` (ember / amber / steel, not alert red). Exercise rows show planned set marks. Live Train leads with the clock. Summary leads with duration, volume, and sets. Suggestion-engine contracts are unchanged. |
| Q9 | Lifestyle tab polish | **Landed (wellbeing hero)** | Lifestyle | Wellbeing opens on the quality-of-life arcs and a 30-day line. Both draw in one canvas and hold still under Reduce Motion. The readiness card no longer says “Active Recovery.” |
| Q10 | Chat polish | **Landed (transcript)** | Chat | ARIA's replies sit on the page. Your messages stay in one quiet well. Thinking uses a paused clock (≤12 Hz), not a looping label. Chart cards say when there is nothing to draw. The header names the readiness band instead of painting a second ring. Dummy ARIA stays default. |
| Q11 | Onboarding / auth | **QUALITY** | Onboarding | Interview + Forge prep + age-gate (13+). DEBUG skip only. Age-blocked is clinical-legal, not coach. Reduce Motion on interview voice delay exists; ambient motion should be audited on-device. |
| Q12 | Settings / You | **QUALITY** | Settings | Hero + destinations grid is dense. Privacy row is honest about the missing URL. Export my data opens the on-device file surface (preparing, quiet, ready, and write-failed). Backend URL editor is a tester foot-gun — keep Dummy as default; do not expose a live Bedrock toggle in TestFlight. |
| Q13 | Watch Home | **Landed (Watch Home)** | Watch | The score sits in `ReadinessRing`, tinted by the Peak / Good / Fair / Low hex in `shared/readiness.json`. An unmeasured morning is an em dash and “Not yet”, not a Low score. The nest stays on onboarding, flat ember core included. One mark per screen. The ring does not tick; the nest clock is 12 Hz and pauses under Reduce Motion. |
| Q14 | Widgets / Live Activities / StandBy | **QUALITY** | Widgets | Shared `WidgetChrome` + App Group snapshot. Placeholders exist. Empty Support glance is good. StandBy uses Nest face (correct — brand, not readiness). Lock Screen / home-screen type is still caption-sized fixed. |
| Q15 | Three readiness palettes | **QUALITY** | Home / Chat / Theme | `HomeReadiness` (Peak/Good/Fair/Low · vitality/ember/steel/alert), `Theme+Readiness` (Primed/Ready/Moderate/**Recovery** · success/steel/warning/danger), ForgeCore `ReadinessBand`. Unifying is a design decision, not a drive-by. Home keeps its own words; Theme’s “Recovery” label is a later copy pass. |
| Q16 | `AriaLogo.png` still in the catalog | **QUALITY / retire** | Assets | `Assets.xcassets/AriaLogo.imageset/AriaLogo.png` (~505 KB). Chime still names asset `"AriaLogo"` (`AriaWelcomeChime`). Live UI mark is procedural Nest. **List for retirement** once the chime uses a generated frame or silence. Do not add new raster brand assets. |
| Q17 | Dead Home hero card | **QUALITY** | Home | `HomeHeroReadinessCard` is unused. Leave it this PR; delete in a cleanup once the ring-field hero has soaked. |
| Q18 | Chat empty “Recovery is part of training” | **Landed** | Chat | The calm empty line is “We can keep tonight light.” It does not say recovery. |
| Q19 | Core “recovery-first session” strings | **QUALITY** | ForgeCore / backend | `WorkoutSuggestionEngine` and Lambda `workout_suggestion.py` still say “recovery-first session”. Not on Home. Do not change in this PR (could overlap coaching contracts). Follow-up copy PR. |
| Q20 | Dynamic Type / large text on Watch & widgets | **QUALITY** | Watch, Widgets | Watch Home’s score and band word scale with the title and caption styles, and shrink to 70% before they clip. The rest of the wrist, and the widgets, still use fixed sizes. |
| Q21 | On-device VoiceOver / Reduce Motion matrix | **QUALITY** | All | Watch `QA_CHECKLIST.md` exists. iPhone has no equivalent device matrix. Tess should run one before external testers. |
| Q22 | Messages extension | **QUALITY** | iMessage | Invite bubbles have labels. Privacy manifest is present. Not a TestFlight install blocker. |
| Q23 | Marketing version `1.0` / build `1` | **FLAG** | Signing | Fine for first TF; bump `CURRENT_PROJECT_VERSION` per upload. Display name `"Forge "` has a trailing space — tidy later, not a blocker. |

---

## 3. Screen and flow inventory

### 3.1 Onboarding and auth

| Flow | Files | Empty | Loading | Error | A11y |
|------|-------|-------|---------|-------|------|
| Welcome / sign-in / sign-up | `AuthWelcomeView`, `AuthSignInView`, `AuthSignUpFlowView` | Auth empty fields only | Progress on submit | Inline field errors | Partial VoiceOver; Nest mark on welcome |
| Interview onboarding | `OnboardingView`, `OnboardingCoordinator`, `AriaInterviewLayout`, `AriaForgePrepView` | Age-blocked (≥13) | `isPrepping` / `needsForgePrep` | Age block + reset | Reduce Motion on interview voice; ambient bloom not fully frozen |
| Health permissions | HealthKit prompt via usage strings; `DataPermissionsView` | Denied path exists | Pulling… | `authorizationErrorMessage` / ingest error | Usage strings are shippable |

**Gap:** no illustrated “why Health” interstitial at Oura quality. Denied Health still reaches Home with sample-pack / offline pills (good). Prep screen should stay Dummy.

### 3.2 Home

| Block | Files | Empty | Loading | Error | A11y |
|-------|-------|-------|---------|-------|------|
| Greeting + Health pill | `HomeView` / `HomeHeaderView` | Offline pill, tap to reconnect | “Pulling…” / “Reconnecting…” | Ingest warning + cloud sync error | Header traits; pill hint |
| Readiness hero | `HomeHeroCards` + `HomeReadinessViews` | Em dash and “Not yet” when nothing is measured; status line explains what is missing | Refresh is pull-to-refresh only | Same ingest line | Ring-field score, band word, vitals rows. Reduce Motion freezes the orbit |
| ARIA briefing | `HomeARIABriefingCard` | Compact when quiet mode | — | — | Mark is `accessibilityHidden` inside identity; card has copy |
| Cycle / support | `HomeCycleModule` | Hidden when no consent / entry always shown | — | — | Partial |
| Lifestyle preview / widgets / agenda / win / day tiles / streak | `HomeCards`, `HomeWidgetBoard` | Widget empty copy; win “Nothing logged yet” | — | — | **This PR** fills gaps |
| 7-day signal | `HomeTrendSection` | Coach empty (this PR) | Skeleton when `dataLoadState == .loading` (this PR) | Relies on header ingest | VoiceOver series summary (this PR) |

Pull-to-refresh calls `AppStore.refreshDailyData(force:)`. Dummy / test-ready pack is explicit in the status pill (“Sample data · connect Apple Health”).

### 3.3 Sleep

| Tab | Empty | Loading | Error | Notes |
|-----|-------|---------|-------|-------|
| Night | `ForgeEmptyStateCard` — does not ask ARIA when there is no night (`HealthKitSleepService.dayEmptyCopy`) | `SleepSurfacePresence` keys off load + empty | Health offline | Strong empty copy |
| Alarm / sounds / wake | Configured vs none | Sound engine load | Audio session | Reduce Motion on wake orb; iOS 27 audio taps are the deploy-target trap (B2) |
| Energy schedule | Sheet | — | — | Secondary |

Quality: stage bars and insight cards are good; 14/30-day trend is not Oura-grade yet.

### 3.4 Train

| State | Treatment |
|-------|-----------|
| No plan | `WorkoutEmptyState` + write-session CTA |
| Plan ready | Suggestion box + habit learner + sports shelf |
| Active | `ActiveWorkoutView` + Live Activity |
| Summary | `WorkoutSummaryView` |
| History | `ForgeEmptyState` |
| Library | `ContentUnavailableView` |

Quality: set rows and rest timer are functional, not premium. Watch workout coordinator is further along on VoiceOver.

### 3.5 Lifestyle

Nutrition / restaurants / wellbeing / lifetime / places / hydration / cooking. Loading skeleton when `dataLoadState == .loading && !hasMeaningfulLifeSignal`. Empty card when Health is offline. Charts exist in wellbeing + health cards. Places use location usage string. QoL band colors need to stay non-clinical.

### 3.6 Chat (ARIA)

`ChatEmptyStateView` + `MessageListView` + input + voice orb. Empty stays Nest-hero. ARIA's replies are page text; yours sit in one quiet well. Thinking is a paused clock. A chart card with no values says so. The header names the readiness band. Errors surface as assistant text (Dummy never “connection drop” for wobble — prompt guard on live path). **Dummy stays default.** Do not add a TestFlight Bedrock toggle.

### 3.7 Settings / You / Stats

`ProfileTabView` → `SettingsPageView`, editors, devices, data permissions, about, memory vault. Stats: `ProgressPageView` with skeleton + empty cards. Privacy row is the B1 badge. “What ARIA sees” inspector is good for testers.

### 3.8 Watch

Home / onboarding / sleep / workout / mindfulness / lifestyle / week. `QA_CHECKLIST.md` + `XCODE_SETUP.md`. Watch Home’s readiness mark is the band-tinted ring. Reduce Motion and Minimal Animation still freeze the onboarding nest and the breathing orb. Complications have labels. Companion independence banner when phone is missing. Location never leaves the watch (manifest comment is accurate).

### 3.9 Widgets and Live Activities

Today, Readiness, Hydration, Sleep, Cycle, Support, Lifestyle, StandBy nest. `HomeWidgetSnapshot` App Group contract is tested in ForgeCore. Placeholders use `.preview`. Empty Support glance is coach-toned. Live Activities: workout + fertile window, with labels.

---

## 4. Permissions and usage-description strings

Shipped on iPhone (`Info-Add.plist` + `INFOPLIST_KEY_*`):

| Key | Quality |
|-----|---------|
| `NSHealthShareUsageDescription` | Good, specific |
| `NSHealthUpdateUsageDescription` | Good |
| `NSHealthClinicalHealthRecordsUsageDescription` | Good, narrow |
| `NSHealthClinicalHealthRecordsShareUsageDescription` | Same text as usage — acceptable |
| `NSCalendarsFullAccessUsageDescription` | Good; demo-calendar honesty |
| `NSCalendarsUsageDescription` | Older “busy windows” variant in pbxproj — slightly diverges from Full Access; align later |
| `NSCameraUsageDescription` | Good (meds + barcodes, on-device) |
| `NSContactsUsageDescription` | **Removed.** Contacts is picker-only (`CNContactPickerViewController`). No permission prompt; only tapped contacts return. The system picker needs no usage string. |
| `NSLocationWhenInUseUsageDescription` | Good (Maps meals) |
| `NSMicrophoneUsageDescription` | Good |
| `NSSpeechRecognitionUsageDescription` | Good |
| `NSAppleMusicUsageDescription` | **Placeholder on main** — #360 |

Watch extras: always-location + motion. No `NSPhotoLibrary*` / Bluetooth usage strings — confirm no API calls that would reject the build.

---

## 5. Privacy manifest and legal

### `PrivacyInfo.xcprivacy` (iPhone)

- `NSPrivacyTracking` false; no tracking domains.
- Accessed API: UserDefaults `CA92.1` only.
- Collected: Health, Fitness, Email, UserID, OtherUserContent — all linked, not used for tracking, purpose App Functionality.

**Gaps (quality, not instant reject):** File Timestamp / System Boot Time / Disk space are not declared. Audit any `getattrlist` / `stat` / `Date()` boot math before a later iOS if App Store starts flagging. Widget and Messages manifests are thinner (correct if they do not collect).

### `privacyPolicyURLString`

```swift
static let privacyPolicyURLString = "https://akshithkonda1.github.io/Forge/privacy.html"
```

The policy text is `docs/privacy-policy.md`. It matches the manifest (Health, Fitness, email, user id, other user content, no tracking) and the on-device promise in `ForgePrivacyCopy`.

---

## 6. Signing, export, config

| Setting | Value | Gap |
|---------|-------|-----|
| Team | `L85K85Q7MB` | Confirm App Store Connect membership |
| Style | Automatic | Fine for TF; document who archives |
| Bundle IDs | `com.forge.ForgeSwift` + extensions | Must exist in the portal |
| Entitlements | HealthKit (+ records, background), MusicKit, CloudKit, App Group, aps | `aps-environment` development |
| Version | 1.0 (1) | Bump build each upload |
| Deploy | 27.0 | B2 |
| `FORGEEnvironment` | `dummy` | Correct |
| `FORGEAPIBaseURL` | empty | Correct — no loopback |
| ExportOptions | `ForgeSwift/ExportOptions.plist` | `method` `app-store-connect`. `scripts/archive-forge.sh` |
| Capability: Health Records | entitled | Matches usage strings |

`scripts/generate_client_config.py --dummy-offline` is the TestFlight-safe plist path. A live archive is a later cutover (WS1), not this ship.

---

## 7. Reduce Motion, VoiceOver, Dynamic Type

| Area | Reduce Motion | VoiceOver | Dynamic Type |
|------|---------------|-----------|--------------|
| Home aurora / field / vitals | Yes (this PR completes entrance + chart + streak) | Yes on hero, trend, agenda (this PR) | Home tokens now text-style based; other Home chips still mix |
| Sleep / Train / Lifestyle / Chat | Partial (orbs, some sheets) | Partial | Mostly fixed `size:` |
| Settings | Low motion need | Rows unlabeled in places | Fixed |
| Watch | Home ring is still. Nest and breathing orb pause under Reduce Motion, always-on, and Minimal Animation. | Strong | Home score scales with Dynamic Type. Other wrist type is still fixed. |
| Widgets | N/A / still | Labels on most | Weak |
| Splash / auth | Partial | Partial | Weak |

`FDS.adaptiveAnimation` exists but is rarely used. Prefer `@Environment(\.accessibilityReduceMotion)` at the view, as Home now does.

---

## 8. Brand and copy locks (audit)

| Lock | Tip state |
|------|-----------|
| Nest mark procedural, no PNG brand | Live UI uses `AriaNest*` / `AuroraOrbView`. `AriaLogo.png` remains for the welcome chime asset name — **retire later**. |
| Ring-field only for Home readiness | Phone Home paints `AriaRingFieldHero` from `AriaRingFieldGeometry` at `HomeMetrics.heroFieldSize` (five ellipses), above the Today header and the tappable track row. Watch Home uses the band-tinted `ReadinessRing`; the nest stays on onboarding. |
| Friend-coach, no clinical copy | Home easy-day copy fixed here. Theme label “Recovery” and Core/backend “recovery-first session” remain. |
| Never “recovery week” / “recovery-first” | Tests in this PR lock Home CTA copy. Memory tests already ban “recovery week”. |
| Dummy ARIA default | Unchanged. |

---

## 9. Overlap with #360 (do not touch)

#360 files: `ForgeCore/Package.swift` (PromptGuardTests line), `project.pbxproj` (Apple Music string only after revert), `dummy_orchestrator.py`, `test_nyx_eval_gates.py`, `routes/devices.py`, `test_backend_handler.py`, `ARIA_INTELLIGENCE_PLAN.md`.

This PR: `docs/testflight-readiness.md` + Home Swift + existing `TrainSleepUsableTests.swift`. No Package.swift, no pbxproj, no backend.

---

## 10. Suggested next PRs (one surface each)

See the Home PR body for the same list. Short form:

1. **Sleep** — landed: last-night hero and stage ribbon (share of time). Bout timeline still waits on `SleepResearchHook.timeline`.
2. **Train** — landed: idle / live / summary chrome. Suggestion-engine contracts unchanged.
3. **Lifestyle** — landed: wellbeing opens on the QoL hero and trend.
4. **Chat** — landed: the transcript reads as a page. Dummy stays.
5. **Onboarding** — Health why-screen + motion freeze; no graph changes.
6. **Settings + legal** — wire Akshith’s URL; tidy Privacy row; no Bedrock toggle.
7. **Watch Home** — this branch. Score in `ReadinessRing` tinted by `shared/readiness.json`. Unmeasured mornings say “Not yet”. Nest (ember core) stays on onboarding. The ring does not tick.
8. **Widgets** — snapshot empty/error, type, StandBy Nest-only.

Parallel (not UI): deploy-target 26.x with real `@available` (B2); `ExportOptions.plist`; retire `AriaLogo.png`; unify readiness vocabulary after a design call.

---

*Audit is a snapshot of tip + this Home pass. Re-run the blocker table after #351, #352, and #360 land.*
