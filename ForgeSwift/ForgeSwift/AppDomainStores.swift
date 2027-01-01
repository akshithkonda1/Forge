import Foundation
import Observation
import ForgeCore

// MARK: - Domain stores
//
// AppStore used to hold all app state as one ObservableObject. A change to
// any of its 66 published properties re-rendered every view holding the
// store (123 of them). The state now lives in these @Observable stores,
// grouped by domain. SwiftUI tracks each property a view actually reads, so a
// view re-renders only when something it shows changes.
//
// AppStore owns one instance of each store (AppStore.swift). Call sites reach
// state through it by domain: `store.health.readiness`,
// `store.navigation.activeTab`; inside AppStore, `health.readiness`.
//
// Persisted properties use a private tracked backing value behind a computed
// accessor, so the side effect runs on every write — including in-place
// mutation such as `profile.userProfile.name = …` — whoever makes it.
// Self-contained persistence lives here. Effects that need AppStore (the
// Keychain profile write, notification resync) go through the `on…` hooks
// AppStore installs in its init.

/// Sign-in, onboarding and first-meeting state.
@MainActor
@Observable
final class SessionStore {
    /// Set once "Delete local data" has erased, or a restore is staged. Forge
    /// then shows only the close-and-reopen screen until the next launch
    /// finishes the job. In memory only: a fresh process starts without it.
    var restartNotice: ForgeRestartNotice? = nil {
        didSet {
            // Erase and restore both land here. Drop any waiting Siri route
            // so it cannot run against data that is about to disappear.
            if restartNotice != nil {
                _ = PendingSiriRoute.consume()
            }
        }
    }

    private var storedIsOnboarded = false
    var isOnboarded: Bool {
        get { storedIsOnboarded }
        set {
            storedIsOnboarded = newValue
            UserDefaults.standard.set(newValue, forKey: AppStore.onboardedDefaultsKey)
            // simctl `defaults read` sees the on-disk plist. Without a
            // flush the launch-stability prep watchdog keeps reading the
            // pre-launch handoff flags for tens of seconds.
            UserDefaults.standard.synchronize()
        }
    }
    var onboardingStep: Int = 0

    // Auth (local session gate — production wires IdP tokens)
    private var storedIsAuthenticated = false
    var isAuthenticated: Bool {
        get { storedIsAuthenticated }
        set {
            storedIsAuthenticated = newValue
            UserDefaults.standard.set(newValue, forKey: AppStore.authDefaultsKey)
        }
    }
    var authProvider: String = ""
    var authEmail: String = ""

    /// Visual first-meet page. Completes once; first login or first ARIA tap.
    private var storedHasMetAria = UserDefaults.standard.bool(forKey: AppStore.ariaMeetKey)
    var hasMetAria: Bool {
        get { storedHasMetAria }
        set {
            storedHasMetAria = newValue
            UserDefaults.standard.set(newValue, forKey: AppStore.ariaMeetKey)
        }
    }
    var showAriaMeetOnLaunch: Bool = true

    /// First conversation with ARIA. Completes once; replay from Settings.
    private var storedHasCompletedAriaUseOnboarding = UserDefaults.standard.bool(forKey: AriaUseOnboarding.storageKey)
    var hasCompletedAriaUseOnboarding: Bool {
        get { storedHasCompletedAriaUseOnboarding }
        set {
            storedHasCompletedAriaUseOnboarding = newValue
            UserDefaults.standard.set(newValue, forKey: AriaUseOnboarding.storageKey)
        }
    }
    var isInAriaFirstBond: Bool = false

    /// Jump-point tutorial: unused Health → personal indexes → ARIA → mosaic win.
    var mosaicTutorial: ForgeTutorial.State = AppStore.loadMosaicTutorial()
    /// The chapter the tour last opened and spoke for, this launch only. The card
    /// leaves and returns (keyboard up, view rebuilt) without the chapter changing,
    /// and it must not open the tab or speak again when it does.
    var tourAnnouncedBeat: ForgeTutorial.Beat?
}

/// The person's profile, training habits and settings.
@MainActor
@Observable
final class ProfileStore {
    /// Runs after every profile write. AppStore persists it to the Keychain
    /// under the signed-in user's key.
    @ObservationIgnored var onUserProfileChange: (@MainActor () -> Void)?
    /// Runs after a notification setting changes. AppStore reschedules.
    @ObservationIgnored var onNotificationPreferencesChange: (@MainActor () -> Void)?

    private var storedUserProfile: UserProfile = emptyProfile
    var userProfile: UserProfile {
        get { storedUserProfile }
        set {
            storedUserProfile = newValue
            onUserProfileChange?()
        }
    }

    // Training habits — the algorithmic learner behind the Train suggestion box.
    // Records what this person trains on which weekday (and whether ARIA or the
    // user owns the plan) so ARIA can predict instead of asking every time.
    private var storedTrainingHabits = TrainingHabits()
    var trainingHabits: TrainingHabits {
        get { storedTrainingHabits }
        set {
            storedTrainingHabits = newValue
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: AppStore.trainingHabitsKey)
            }
        }
    }

    // Quiet mode — damp proactive noise (persisted)
    private var storedQuietMode = UserDefaults.standard.bool(forKey: "forge.quiet.mode.v1")
    var quietMode: Bool {
        get { storedQuietMode }
        set {
            storedQuietMode = newValue
            UserDefaults.standard.set(newValue, forKey: "forge.quiet.mode.v1")
            AriaContextStore.shared.setQuietMode(newValue)
        }
    }

    /// Metabolic Health pillar: the meals ↔ glucose story plus Apple Watch-derived
    /// estimates. Default ON — the feature ships today, so switching it off is a
    /// deliberate act. When off, `MetabolicHealthSnapshot.evaluate` returns
    /// `.empty` and every metabolic surface hides.
    private var storedMetabolicHealthEnabled = AppStore.isMetabolicHealthEnabled()
    var metabolicHealthEnabled: Bool {
        get { storedMetabolicHealthEnabled }
        set {
            storedMetabolicHealthEnabled = newValue
            UserDefaults.standard.set(newValue, forKey: AppStore.metabolicHealthKey)
        }
    }

    private var storedNotificationSettings: AppNotificationSettings = ForgePersistence.loadNotificationSettings()
    var notificationSettings: AppNotificationSettings {
        get { storedNotificationSettings }
        set {
            storedNotificationSettings = newValue
            ForgePersistence.saveNotificationSettings(newValue)
            onNotificationPreferencesChange?()
        }
    }

    private var storedBriefNotificationsEnabled: Bool = ForgePersistence.loadBriefNotificationsEnabled()
    var briefNotificationsEnabled: Bool {
        get { storedBriefNotificationsEnabled }
        set {
            storedBriefNotificationsEnabled = newValue
            ForgePersistence.saveBriefNotificationsEnabled(newValue)
            onNotificationPreferencesChange?()
        }
    }

    private var storedNutritionPreferences: NutritionPreferences = ForgePersistence.loadNutritionPreferences()
    var nutritionPreferences: NutritionPreferences {
        get { storedNutritionPreferences }
        set {
            storedNutritionPreferences = newValue
            ForgePersistence.saveNutritionPreferences(newValue)
        }
    }
}

/// Readiness, metrics, sleep, history and the Health / cloud sync status.
@MainActor
@Observable
final class HealthDataStore {
    // Readiness & Metrics — empty until Apple Health (or a log) writes something real.
    var readiness: ReadinessData = emptyReadiness
    /// Response vs this person's own 30-day baseline. Nil until the first
    /// off-main pass finishes. Effort is inside the picture and is not part
    /// of the score.
    var baselinePicture: BaselinePicture?
    var dailyMetrics: DailyMetrics = emptyMetrics

    var sleepData: [SleepData] = []

    // History & Records
    var workoutHistory: [WorkoutHistory] = []
    var personalRecords: [PersonalRecord] = []
    /// Lifecycle of refreshDailyData(), the load that populates the two properties
    /// above. Progress's skeleton keys off `.loading` for the first-load case only
    /// -- see ProgressPageView.isInitialLoading.
    var dataLoadState: DataLoadState = .idle

    // Streak tracking — consecutive calendar days with a completed session.
    var currentStreak: Int = 0

    var healthKitLive: Bool = false
    /// First Health sync after connect — You / Home show “Pulling…”, not a blank Home.
    var isHealthKitPulling: Bool = false
    /// Last successful metrics refresh (Home status pill).
    var lastMetricsRefresh: Date? = nil
    /// True when today's numbers came from ForgeCore's Test-Ready Health pack
    /// because Apple Health had nothing. Never set from a real sample.
    var usingTestReadyHealthPack: Bool = false
    /// Ingest sources last seen on `/dashboard/today` (Apple Health, Oura, …).
    /// Includes connected providers whose metrics have not landed yet.
    var metricSources: [String] = []
    /// Providers whose metrics have actually landed on `/dashboard/today`.
    var landedMetricSources: [String] = []
    /// Connection lifecycle from `/dashboard/today` (`connected`, `syncing`, …).
    var connectionStatuses: [String: String] = [:]
    /// Server-side sync failures that should not be dressed up as coaching.
    var lastCloudSyncError: String? = nil
    /// Health / calendar ingest failures with a reason, never a silent crash.
    var lastLifeIngestError: String? = nil
    var lastCloudSyncAt: Date? = nil
    var remoteSleepInsight: String? = nil
    var remoteProgressReview: String? = nil
    var orchestratedPredictions: PredictiveOrchestrationResponse? = nil
    /// Authoritative cardiac/vitals emergency. Home, Readiness, Chat, and
    /// notifications all read this until the person acknowledges it.
    var activeCardiacEmergency: AriaCardiacEmergency? = nil
    var cardiacEmergencySheetPresented: Bool = false
    var cardiacCountdownRemaining: Int = 30
    var unacknowledgedCardiacEscalation: Bool = false
}

/// Today's plan and the live workout session.
@MainActor
@Observable
final class WorkoutStore {
    // Today's Workout — written by AriaPlanEngine from this person's life, never a catalog default.
    var todayWorkout: WorkoutPlan? = nil

    // Active Workout State
    var isWorkoutActive: Bool = false
    var currentExerciseIndex: Int = 0
    var currentSet: Int = 1

    /// When set, Train presents the library detail so ARIA can show the move.
    var pendingShowHow: ExerciseDefinition? = nil
}

/// The ARIA conversation: transcript, momentum, coach routing and voice.
@MainActor
@Observable
final class ChatStore {
    var chatMessages: [ChatMessage] = []
    var isGeneratingResponse: Bool = false

    /// Durable memory anchors (goals, injuries, standing insights) — not full history.
    var durableMemoryAnchors: [String] = []

    // Chat momentum — lives here (not in the view) so XP and level survive
    // relaunches and stay consistent with the rest of the ARIA context.
    private var storedChatXP = UserDefaults.standard.integer(forKey: AppStore.chatXPKey)
    var chatXP: Int {
        get { storedChatXP }
        set {
            storedChatXP = newValue
            UserDefaults.standard.set(newValue, forKey: AppStore.chatXPKey)
        }
    }
    private var storedChatLevel = max(1, UserDefaults.standard.integer(forKey: AppStore.chatLevelKey))
    var chatLevel: Int {
        get { storedChatLevel }
        set {
            storedChatLevel = newValue
            UserDefaults.standard.set(newValue, forKey: AppStore.chatLevelKey)
        }
    }

    /// Message currently being typewriter-revealed (nil when idle).
    var streamingMessageId: String? = nil
    var streamingVisibleCount: Int = 0

    /// Nil means ARIA picks the specialist. Persisted so the same coach comes back.
    private var storedPinnedCoachAgent: AriaCoachAgent? = AriaCoachAgent(
        rawValue: UserDefaults.standard.string(forKey: "forge.aria.pinnedCoach.v1") ?? ""
    )
    var pinnedCoachAgent: AriaCoachAgent? {
        get { storedPinnedCoachAgent }
        set {
            storedPinnedCoachAgent = newValue
            UserDefaults.standard.set(newValue?.rawValue ?? "", forKey: "forge.aria.pinnedCoach.v1")
        }
    }

    /// Last specialist that actually answered. Header and bubbles read this.
    var lastRoutedCoachAgent: AriaCoachAgent = .aria
    /// Every worker spawned for the last turn. Header lists them when there
    /// is more than one.
    var lastCoachWorkers: [AriaCoachWorker] = []

    var ariaVoiceMode: Bool = false
    /// One-shot: open the voice orb on the next chat appear / handoff. Cleared
    /// after consume so a sticky Voice tab does not re-listen on every visit.
    var ariaVoiceLaunch: Bool = false
    var ariaPendingChatPrompt: String? = nil
    /// Cycle intimacy CTA → seeded ARIA conversation (user opener + ARIA opening).
    var pendingIntimacySession: IntimacyChatSession? = nil
    var lastSuggestedActions: [String] = []
    /// Voice-first safety session from the latest reply (triage / escalate /
    /// resolved). Chat turns ARIA's voice on or off from it.
    var ariaSafetySession: AriaSafetySession? = nil
    var showContextInspector: Bool = false

    // AI Configuration
    var aiModelAvailable: Bool = false
}

/// The selected tab and the one-shot deep-link requests the shell consumes.
@MainActor
@Observable
final class NavigationStore {
    var activeTab: TabItem = .home
    var pendingProfileSubTab: String? = nil
    /// When true, main shell presents Cycle Health full-screen (Settings / Home deep-link).
    var pendingCycleHealthOpen: Bool = false
    /// Optional Cycle pane: "me" or "partner".
    var pendingCyclePane: String? = nil
    /// When true, Cycle Health opens the sharing sheet on top. Set by the
    /// `forge://cycle/sharing` deep link the Messages extension uses when it has
    /// no invite staged and has to hand the user back to the app.
    var pendingCycleSharingOpen: Bool = false
    /// Lifestyle sub-segment deep link: `nutrition` | `restaurants` | `wellbeing` | `aiOptimization` | `home` / `tomorrow`
    var pendingLifestyleSegment: String? = nil
    /// When true, main shell presents Hydration full-screen.
    var pendingHydrationOpen: Bool = false
    /// Sleep page leaf: `alarms` / `wake` opens the Wake tab.
    var pendingSleepTab: String? = nil
    /// Shell presents the Medicine / clinical-data (non-PHI) page.
    var pendingClinicalOpen: Bool = false
}
