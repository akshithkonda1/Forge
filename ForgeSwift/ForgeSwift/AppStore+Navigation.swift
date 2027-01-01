import Foundation
import Combine
import UIKit
import ForgeCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Pure consume of a Home / tab → chat handoff. Lives next to `openChat`
/// so the one-shot voice launch cannot drift from how ChatView reads it.
enum ARIAChatHandoff {
    struct Intake: Equatable {
        var pendingPrompt: String?
        var voiceLaunch: Bool
        var intimacySession: IntimacyChatSession? = nil
    }

    struct Result: Equatable {
        var prompt: String?
        var startVoice: Bool
        var autoSend: Bool
        var intimacySession: IntimacyChatSession? = nil
    }

    static func consume(_ intake: Intake) -> Result {
        if let session = intake.intimacySession {
            return Result(prompt: nil, startVoice: false, autoSend: false, intimacySession: session)
        }
        let trimmed = intake.pendingPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = (trimmed?.isEmpty == false) ? trimmed : nil
        return Result(
            prompt: prompt,
            startVoice: intake.voiceLaunch,
            autoSend: prompt != nil && !intake.voiceLaunch,
            intimacySession: nil
        )
    }
}

extension AppStore {

    /// Widget taps enqueue milliliters. Write them to HealthKit now that we
    /// are in the app process that actually holds the entitlement.
    func flushPendingWidgetWater(openHydrationOnSuccess: Bool = false) async {
        let pending = PendingWaterLog.drain()
        guard pending > 0 else { return }
        do {
            try await HealthKitManager.shared.logWater(milliliters: pending)
            await HealthKitManager.shared.refreshHydration()
            publishHomeWidgets()
            if openHydrationOnSuccess {
                navigation.pendingHydrationOpen = true
            }
        } catch {
            PendingWaterLog.enqueue(pending)
        }
    }

    func publishHomeWidgets() {
        let nights = health.sleepData.compactMap { entry -> CircadianRhythm.Night? in
            guard let onset = entry.onset, let wake = entry.wake, wake > onset else { return nil }
            return CircadianRhythm.Night(onset: onset, wake: wake, asleepHours: entry.totalHours)
        }.sorted { $0.wake < $1.wake }
        let phase = CircadianRhythm.phase(from: nights)
        let nowHour = CircadianRhythm.hourOfDay(Date())
        let windowTitle = phase.map { CircadianRhythm.window(atHour: nowHour, phase: $0).title }

        let cycle = MenstrualHealthStore.shared
        let waterMl = HealthKitManager.shared.todayWaterMilliliters
        let waterTarget = LifestyleTargets.hydrationMilliliters(
            profile: profile.userProfile,
            overrides: profile.nutritionPreferences,
            activeCalories: Double(health.dailyMetrics.activeCalories),
            cycle: {
                guard cycle.settings.enabled else { return .none }
                switch cycle.snapshot.phase {
                case .menstruation: return .menstruation
                case .luteal: return .luteal
                default: return .none
                }
            }()
        )

        let feeling = SleepData.lastNight(in: health.sleepData).flatMap { SleepFeelingStore.feeling(on: $0.date) }
        let asleepOldestFirst = Array(health.sleepData.map(\.totalHours).reversed())
        let needHours = HealthKitSleepService.shared.estimatedSleepNeed(from: health.sleepData)
        let byDate = SleepDebtMeter.uniquedNightsByDate(health.sleepData.map { ($0.date, $0.totalHours) })
        let stretch = SleepDebtMeter.make(
            nightsByDate: byDate,
            needHours: needHours,
            asleepHoursOldestFirst: asleepOldestFirst
        ).stretchHours
        let decision = SleepTonightDecision.current(
            feeling: feeling,
            shortStretchHours: asleepOldestFirst.isEmpty ? 0 : stretch,
            lowEnergyDay: health.readiness.overall < 60
        )
        let windDownBase = WindDownPredictor.plan(
            recentOnsets: health.sleepData.compactMap(\.onset),
            recentSleepMinutes: health.sleepData.map { $0.totalHours * 60 }
        )
        let windDown = windDownBase.map { WindDownPredictor.applyingDecision($0, decision: decision) }
        let snapshot = HomeWidgetSnapshot(
            readiness: health.readiness.overall,
            readinessLabel: health.readiness.hasScore ? ReadinessBand(score: health.readiness.overall).label : "—",
            sleepHours: SleepData.lastNight(in: health.sleepData)?.totalHours ?? Double(health.dailyMetrics.totalSleep) / 60,
            sleepScore: SleepData.lastNight(in: health.sleepData)?.score,
            sleepWindowTitle: windowTitle,
            tonightWindDown: windDown?.windDownStart,
            sleepNeedHours: asleepOldestFirst.isEmpty ? nil : needHours,
            shortStretchHours: asleepOldestFirst.isEmpty ? nil : stretch,
            tonightNextAction: decision.glanceLine,
            hydrationMl: waterMl,
            hydrationTargetMl: waterTarget,
            cyclePhase: cycle.settings.enabled ? cycle.snapshot.phase.rawValue : nil,
            cycleDay: cycle.settings.enabled ? cycle.snapshot.dayInCycle : nil,
            qol: LifestyleWidgetBridge.currentQOL(),
            topRecommendation: LifestyleWidgetBridge.currentRecommendation(),
            workoutName: workout.todayWorkout?.name
        )
        HomeWidgetSnapshotStore.save(snapshot)
        WatchSnapshotStore.update(reloadWidgets: false) { watch in
            watch.sleepNeedHours = snapshot.sleepNeedHours
            watch.shortStretchHours = snapshot.shortStretchHours
            watch.sleepWindowTitle = snapshot.sleepWindowTitle
            watch.tonightWindDown = snapshot.tonightWindDown
        }
        Task { await SleepActivityCoordinator.publish(from: snapshot) }
    }

    func openChat(with prompt: String, voice: Bool = false, isProactive: Bool = false) {
        if profile.quietMode, !voice, isProactive, health.activeCardiacEmergency == nil { return }
        chat.ariaPendingChatPrompt = prompt
        chat.ariaVoiceMode = voice
        chat.ariaVoiceLaunch = voice
        navigation.activeTab = .chat
    }

    /// Sexual Health & Intimacy CTAs. ARIA speaks first; the human's opener stays short.
    func startIntimacyFlow(_ session: IntimacyChatSession) {
        if self.session.isInAriaFirstBond {
            completeAriaFirstBond()
        }
        chat.pendingIntimacySession = session
        chat.ariaVoiceMode = false
        chat.ariaVoiceLaunch = false
        navigation.activeTab = .chat
    }

    /// Train → library card + ARIA talking the athlete through the lift.
    func showHowToPerform(_ name: String, speakLocally: Bool = true, openChat: Bool = false) {
        let def = ExerciseLibrary.match(name)
        if let def {
            workout.pendingShowHow = def
            if speakLocally {
                AriaTrainVoice.speakHowTo(def)
            }
        }
        if openChat || def == nil {
            self.openChat(
                with: "Show me how to do \(name). Walk me through setup, cues, common faults, and a regression if my joints complain.",
                voice: true
            )
        }
    }

    /// True when this profile accesses Cycle Health strictly in supporter / partner mode
    /// (male or non-cycling profile without personal cycle tracking enabled).
    var isCycleSupporterProfile: Bool {
        MenstrualHealthStore.shared.isPartnerOnlySupporter(for: profile.userProfile)
    }

    /// Resolved Cycle Health access role for the signed-in user: `.personal` for women /
    /// cycle owners, `.supporter` for men / partners supporting a woman.
    var cycleAccessRole: CycleAccessRole {
        MenstrualHealthStore.shared.accessRole(for: profile.userProfile)
    }

    /// Cycle Health is accessible for both women (personal tracking) and men in
    /// relationships with women (supporter / partner mode, showing ONLY explicitly
    /// shared partner digest data when she shares it).
    var canAccessCycleHealth: Bool {
        true
    }

    /// Deep-link into the shell Cycle Health cover (optional Support pane).
    /// Home no longer hosts its own cover — two full-screen presenters on the
    /// same published flag blanked or stuck the page when opened from Home.
    func openCycleHealth(pane: String? = nil, sharing: Bool = false) {
        let cycleStore = MenstrualHealthStore.shared
        let isSupporterOnly = cycleStore.isPartnerOnlySupporter(for: profile.userProfile)
        let effectiveRequestedPane: String? = {
            if isSupporterOnly, !sharing {
                let normalized = pane?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if normalized == nil || normalized == "me" || normalized == "self" {
                    return "partner"
                }
            }
            return pane
        }()
        let resolved = CycleHealthLaunch.pane(
            requested: effectiveRequestedPane,
            selfTrackingEnabled: cycleStore.settings.enabled,
            hasConsentedPeople: cycleStore.hasSharedPartnerDigest || !cycleStore.consentedPeople.isEmpty,
            defaultToSupport: isSupporterOnly
        )
        navigation.pendingCyclePane = resolved.rawValue
        navigation.pendingCycleSharingOpen = sharing
        navigation.pendingCycleHealthOpen = true
    }

    func openHydration() {
        navigation.pendingHydrationOpen = true
    }

    func openClinicalData() {
        navigation.pendingClinicalOpen = true
    }

    func logGlassFromWidget() async {
        do {
            try await HealthKitManager.shared.logWater(
                milliliters: HydrationEngine.glassMilliliters
            )
        } catch {
            // The widget cannot show an error. Record it so Settings →
            // Reliability explains a glass that never landed.
            ReliabilityLog.noteFailure(.healthKit, .healthWrite, error: error)
        }
        await HealthKitManager.shared.refreshHydration()
        publishHomeWidgets()
    }

    /// Route a `forge://` URL. Returns false for anything unrecognised so the
    /// caller can leave the app where it was rather than guessing.
    @discardableResult
    func handleDeepLink(_ url: URL) -> Bool {
        // Signed-out: do not log water, open ARIA, or follow any other
        // forge:// route. Siri pickup leaves PendingSiriRoute in place so
        // the same link can be delivered once after sign-in.
        guard session.isAuthenticated else { return false }
        guard url.scheme?.lowercased() == "forge" else { return false }
        // forge://cycle/sharing  →  host "cycle", first path component "sharing"
        let segments = ([url.host] + url.pathComponents.filter { $0 != "/" })
            .compactMap { $0?.lowercased() }
        switch segments.first {
        case "cycle":
            let leaf = segments.dropFirst().first
            if leaf == "period-finished" || leaf == "finished" {
                Task { await MenstrualHealthStore.shared.syncSharedPeriodFinished() }
                openCycleHealth()
                return true
            }
            if leaf == "support" || leaf == "partner" {
                openCycleHealth(pane: "partner")
                return true
            }
            openCycleHealth(pane: leaf == "sharing" ? "me" : nil, sharing: leaf == "sharing")
            return true
        case "hydration", "water":
            if segments.dropFirst().first == "log" {
                Task { await logGlassFromWidget() }
            }
            openHydration()
            return true
        case "home":
            navigation.activeTab = .home
            return true
        case "sleep":
            navigation.activeTab = .sleep
            if let leaf = segments.dropFirst().first {
                switch leaf {
                case "wake", "alarms":
                    navigation.pendingSleepTab = "alarms"
                case "night", "tonight", "wind-down", "winddown":
                    navigation.pendingSleepTab = "night"
                default:
                    break
                }
            }
            return true
        case "wake":
            navigation.activeTab = .sleep
            navigation.pendingSleepTab = "alarms"
            let alarmID = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name.lowercased() == "alarm" })?
                .value
                .flatMap(UUID.init(uuidString:))
            SleepWakeStore.shared.ringFromNotification(alarmID: alarmID)
            return true
        case "workout", "train":
            navigation.activeTab = .workout
            return true
        case "lifestyle":
            navigation.activeTab = .lifestyle
            if let leaf = segments.dropFirst().first {
                navigation.pendingLifestyleSegment = leaf
            }
            return true
        case "clinical", "medicine", "pharmacy", "meds", "medications":
            openClinicalData()
            return true
        case "progress":
            navigation.activeTab = .progress
            return true
        case "profile", "settings":
            navigation.activeTab = .profile
            return true
        case "aria", "chat":
            if segments.dropFirst().first == "weekly" {
                WeeklyAriaReviewStore.shared.showSheet = true
            } else if segments.dropFirst().first == "check" {
                if let opener = AriaHealthRiskBridge.consumePendingChatOpener() {
                    openChat(with: opener, isProactive: false)
                } else {
                    navigation.activeTab = .chat
                }
            } else if segments.dropFirst().first == "cardiac" {
                health.cardiacEmergencySheetPresented = health.activeCardiacEmergency != nil
                if health.activeCardiacEmergency == nil {
                    navigation.activeTab = .chat
                }
            } else {
                let prompt = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name.lowercased() == "prompt" })?
                    .value
                openChat(with: prompt ?? HomeInsightFlow.replyPrompt, voice: false)
            }
            return true
        default:
            return false
        }
    }

    /// Opens the place a tessera is talking about. Train lands on today's
    /// plan without starting it. Chat uses `ask` as the first line.
    func openSurface(_ place: SurfaceTalk.Place, ask: String = "") {
        switch place {
        case .sleep:
            openDestination(.sleep)
        case .train:
            openTrainHome()
        case .water:
            openDestination(.hydration)
        case .move:
            openDestination(.progress)
        case .habits:
            openDestination(.lifestyle, lifestyleSegment: "wellbeing")
        case .chat:
            let line = ask.trimmingCharacters(in: .whitespacesAndNewlines)
            openChat(with: line.isEmpty ? "Help me with today." : line, voice: false)
        }
    }

    func setQuietMode(_ on: Bool) {
        profile.quietMode = on
    }
}
