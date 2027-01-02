import Foundation
import Combine
import UIKit
import ForgeCore
#if canImport(FoundationModels)
import FoundationModels
#endif

extension AppStore {

    /// Rehydrates auth + completed onboarding on cold launch.
    ///
    /// `forge.auth.session.v1` is a leftover UserDefaults bool, not a
    /// session. Production restore authenticates only from
    /// `ForgeAuthClient.shared.session`. Harness / test-ready auth is the
    /// Keychain tester minted by `installTestReadySessionIfNeeded`, never
    /// `AriaForgePrepHandoff.readBool(authDefaultsKey)` and never a leftover
    /// interview flag promoting that bool.
    func restoreOnboardingState() {
        ForgeAuthClient.shared.installTestReadySessionIfNeeded()
        AriaOperatingMode.refresh()
        if let session = ForgeAuthClient.shared.session {
            self.session.isAuthenticated = true
            self.session.authProvider = session.provider
            self.session.authEmail = session.email
            AriaContextStore.shared.configure(userId: session.userId)
        } else {
            self.session.isAuthenticated = false
            self.session.authProvider = UserDefaults.standard.string(forKey: Self.authProviderKey) ?? ""
            self.session.authEmail = UserDefaults.standard.string(forKey: Self.authEmailKey) ?? ""
        }
        // Legacy: onboarded users from before auth gate count as signed in —
        // but only in a debug tester build, never as a silent production login.
        if !self.session.isAuthenticated,
           UserDefaults.standard.bool(forKey: Self.onboardedDefaultsKey),
           ForgeAuthClient.shared.canUseDevOverride {
            self.session.isAuthenticated = true
            self.session.authProvider = self.session.authProvider.isEmpty ? "legacy" : self.session.authProvider
        }
        guard UserDefaults.standard.bool(forKey: Self.onboardedDefaultsKey) else {
            // Keep a leftover interview flag. Clearing it because auth
            // restore lagged made the launch gate keep reading the
            // pre-launch YES while the app never ran finishForgePrep.
            // Do not promote the leftover bool into a signed-in session.
            if AriaForgePrepHandoff.isInterviewComplete {
                restoreUserProfileForCurrentUser()
            } else {
                AriaForgePrepHandoff.validateFlag(
                    isOnboarded: false,
                    isAuthenticated: self.session.isAuthenticated
                )
            }
            if AriaForgePrepHandoff.shouldFinishLeftoverPrepOnRestore(
                isDebugSimulator: TestReadyLaunchPolicy.isRunningOnSimulator,
                isTestHost: ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil,
                isAuthenticated: self.session.isAuthenticated,
                isInterviewComplete: AriaForgePrepHandoff.isInterviewComplete
            ) {
                finishForgePrep()
            }
            return
        }
        restoreUserProfileForCurrentUser()
        self.session.isOnboarded = true
        AriaForgePrepHandoff.validateFlag(isOnboarded: true, isAuthenticated: self.session.isAuthenticated)
    }

    func restoreUserProfileForCurrentUser() {
        let scoped = profileStorageKey()
        if let saved = Self.loadUserProfile(forKey: scoped) {
            self.profile.userProfile = saved
            return
        }
        if scoped != Self.profileDefaultsKey,
           let saved = Self.loadUserProfile(forKey: Self.profileDefaultsKey) {
            self.profile.userProfile = saved
        }
    }

    /// Sign-up path: mark authenticated then run onboarding (HealthKit + profile).
    func beginSignUp() {
        self.session.isAuthenticated = true
        self.session.authProvider = "signup"
        UserDefaults.standard.set("signup", forKey: Self.authProviderKey)
        self.session.isOnboarded = false
        self.session.onboardingStep = 0
        AriaForgePrepHandoff.clearInterviewComplete()
    }

    func applyAuthSession(_ session: ForgeAuthSession, isNewAccount: Bool) {
        if !self.chat.chatMessages.isEmpty {
            persistChatSession()
        }
        AriaContextStore.shared.configure(userId: session.userId)
        authenticate(
            provider: session.provider,
            email: session.email,
            displayName: session.displayName,
            isNewAccount: isNewAccount
        )
        restoreUserProfileForCurrentUser()
        restoreChatHistory()
        WatchAriaConfigBridge.sync(
            firstName: session.displayName.split(separator: " ").first.map(String.init),
            force: true
        )
        AriaOperatingMode.refresh()
    }

    /// Completes auth for returning or new social/email users.
    func authenticate(provider: String, email: String, displayName: String, isNewAccount: Bool) {
        self.session.isAuthenticated = true
        self.session.authProvider = provider
        self.session.authEmail = email
        UserDefaults.standard.set(provider, forKey: Self.authProviderKey)
        UserDefaults.standard.set(email, forKey: Self.authEmailKey)
        if !displayName.isEmpty, self.profile.userProfile.name.isEmpty || self.profile.userProfile.name == "Alex" || isNewAccount {
            self.profile.userProfile.name = displayName
        }
        if isNewAccount || !UserDefaults.standard.bool(forKey: Self.onboardedDefaultsKey) {
            self.session.isOnboarded = false
            self.session.onboardingStep = 0
            self.session.hasMetAria = false
            self.session.showAriaMeetOnLaunch = true
            AriaForgePrepHandoff.clearInterviewComplete()
        } else {
            self.session.isOnboarded = true
            AriaForgePrepHandoff.clearInterviewComplete()
            Task { await refreshDailyData() }
            Task { await SiriRoutePickup.deliver(to: self) }
        }
    }

    func updateProfile(
        name: String? = nil,
        coachingStyle: CoachingStyle? = nil,
        fitnessGoals: [UserFitnessGoal]? = nil,
        experienceLevel: ExperienceLevel? = nil,
        preferredWorkouts: [WorkoutType]? = nil,
        weeklySchedule: [Int]? = nil,
        schedulePlanningMode: SchedulePlanningMode? = nil,
        weeklySplit: [WeeklySplitSlot]? = nil,
        trainingEquipment: TrainingEquipment? = nil,
        equipmentNotes: String? = nil,
        connectedDevices: [String]? = nil,
        age: Int? = nil,
        weightKg: Double? = nil,
        heightCm: Double? = nil,
        gender: Gender? = nil,
        biologicalSex: BiologicalSex? = nil,
        trainingTheme: AriaTrainingTheme? = nil,
        interestTags: [String]? = nil,
        coachingPersonality: ForgeCoachingPersonality.Choice? = nil,
        measurementSystem: MeasurementSystem? = nil
    ) {
        if let name = name { self.profile.userProfile.name = name }
        if let style = coachingStyle { self.profile.userProfile.coachingStyle = style }
        if let goals = fitnessGoals { self.profile.userProfile.fitnessGoals = goals }
        if let level = experienceLevel { self.profile.userProfile.experienceLevel = level }
        if let preferredWorkouts { self.profile.userProfile.preferredWorkouts = preferredWorkouts }
        if let weeklySchedule { self.profile.userProfile.weeklySchedule = weeklySchedule.sorted() }
        if let schedulePlanningMode {
            self.profile.userProfile.schedulePlanningMode = schedulePlanningMode
            // The Train suggestion box follows who owns the week: "rotate for
            // me" hands it to ARIA, "I'll pick the days" keeps it with the user.
            var habits = self.profile.trainingHabits
            habits.setMode(schedulePlanningMode == .rotate ? .ariaLeads : .userLeads)
            self.profile.trainingHabits = habits
        }
        if let weeklySplit { self.profile.userProfile.weeklySplit = WeeklySplit.normalized(weeklySplit) }
        if let trainingEquipment { self.profile.userProfile.trainingEquipment = trainingEquipment }
        if let equipmentNotes { self.profile.userProfile.equipmentNotes = equipmentNotes }
        if let connectedDevices { self.profile.userProfile.connectedDevices = connectedDevices }
        if let age { self.profile.userProfile.age = age }
        if let weightKg { self.profile.userProfile.weight = weightKg }
        if let heightCm { self.profile.userProfile.height = heightCm }
        if let gender { self.profile.userProfile.gender = gender }
        if let biologicalSex {
            self.profile.userProfile.biologicalSex = biologicalSex
            MenstrualHealthStore.shared.enableForBiologicalSexIfNeeded(biologicalSex)
        }
        if let interestTags { self.profile.userProfile.interestTags = interestTags }
        if let coachingPersonality {
            self.profile.userProfile.coachingPersonality = coachingPersonality
            if let preset = coachingPersonality.preset {
                self.profile.userProfile.coachingStyle = preset.legacyCoachingStyle
            }
        }
        if let measurementSystem { self.profile.userProfile.measurementSystem = measurementSystem }
        if let trainingTheme {
            setTrainingTheme(trainingTheme, source: "profile")
            return
        }
        objectWillChange.send()
    }

    /// Stores a new profile photo on disk and records its filename on the profile.
    /// Returns false when the image could not be written.
    @discardableResult
    func setProfilePhoto(_ image: UIImage) -> Bool {
        guard let fileName = ProfileAvatarStore.shared.save(
            image,
            replacing: self.profile.userProfile.avatarFileName
        ) else { return false }
        self.profile.userProfile.avatarFileName = fileName
        objectWillChange.send()
        return true
    }

    func removeProfilePhoto() {
        ProfileAvatarStore.shared.delete(self.profile.userProfile.avatarFileName)
        self.profile.userProfile.avatarFileName = nil
        objectWillChange.send()
    }
    
    // MARK: - Sleep Management
}
