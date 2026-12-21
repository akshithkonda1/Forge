import SwiftUI
import ForgeCore

/// Home → Chat handoff copy. Lives next to the briefing card so chips, mic,
/// deep links, and first-bond needles cannot drift from each other.
enum HomeInsightFlow {
    static let replyPrompt = "Let's talk about my day from today's briefing."
    static let voiceCheckInPrompt = "Voice check-in from today's briefing."
    static let weekPlanPrompt = "Help me plan this week around rest and training."
    static let todayPlanPrompt = "What should I train today based on my readiness?"

    enum Destination: Equatable {
        case sleep, workout, lifestyle, chat
    }

    static func destination(for insight: String) -> Destination {
        let lower = insight.lowercased()
        if HobbyPathEngine.isHobbyQuestion(insight) {
            return .lifestyle
        }
        if lower.contains("hrv") || lower.contains("sleep") || lower.contains("wind-down")
            || lower.contains("caffeine") || lower.contains("tonight") || lower.contains("aria's pick")
            || lower.contains("resting hr") {
            return .sleep
        }
        if lower.contains("workout") || lower.contains("session") || lower.contains("train") || lower.contains("lift") {
            return .workout
        }
        if lower.contains("hydrat") || lower.contains("nutrition") || lower.contains("calorie") || lower.contains("meal") {
            return .lifestyle
        }
        return .chat
    }

    @MainActor
    static func open(_ insight: String, store: AppStore) {
        switch destination(for: insight) {
        case .sleep:
            store.navigation.pendingSleepTab = "day"
            store.navigation.activeTab = .sleep
        case .workout:
            store.navigation.activeTab = .workout
        case .lifestyle:
            store.navigation.pendingLifestyleSegment = lifestyleSegment(for: insight)
            store.navigation.activeTab = .lifestyle
        case .chat:
            store.openChat(with: "Tell me more about: \(insight)", voice: false, isProactive: true)
        }
    }

    static func continuePrompt(briefing: String) -> String {
        let trimmed = briefing.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Continue from today's briefing. Hold tonight's one sleep move — don't offer three options." }
        return "Continue from today's briefing. \(trimmed) Stay decisive on tonight's sleep plan — one Action · because…, lifestyle only."
    }

    @MainActor
    static func persistBriefing(_ briefing: String) {
        let trimmed = briefing.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        AriaContextStore.shared.addInsight("Home briefing: \(trimmed)")
    }

    @MainActor
    static func continueAndPersist(briefing: String) -> String {
        persistBriefing(briefing)
        return continuePrompt(briefing: briefing)
    }

    static func tomorrowPrompt(forecast: ReadinessForecastEngine.Forecast) -> String {
        forecast.chatPrompt
    }

    static func tomorrowPrompt(picture: PredictiveCoach.Picture) -> String {
        "\(picture.forecast.chatPrompt) \(picture.budgets.coachingLine)"
    }

    static func hobbyPrompt(hobby: HobbyPathEngine.Snapshot) -> String {
        hobby.chatPrompt
    }

    /// Hobby / free-day copy lands on Wellbeing, not the nutrition map.
    static func lifestyleSegment(for insight: String) -> String {
        HobbyPathEngine.isHobbyQuestion(insight) ? "wellbeing" : "nutrition"
    }
}

struct HomeARIABriefingCard: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var compact: Bool = false
    @State private var displayedText = ""
    @State private var isTyping = false
    @State private var typewriterTask: Task<Void, Never>? = nil

    private var fullBriefing: String {
        HomeARIABriefingBuilder.build(store: store)
    }

    private var typewriterKey: String {
        let day = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        let band = store.health.readiness.overall / 10
        return "home.aria.typewriter.\(Int(day)).\(band)"
    }

    var body: some View {
        if compact {
            compactBody
        } else {
            fullBody
        }
    }

    private var compactBody: some View {
        Button {
            store.openChat(with: HomeInsightFlow.continueAndPersist(briefing: fullBriefing), voice: false)
        } label: {
            HStack(spacing: FDS.Spacing.sm) {
                ARIAIdentityMark(state: .idle, mood: .energized, size: 22, amplitude: 0.24)
                Text("Talk to ARIA about today")
                    .font(ForgeType.bodyStrong)
                    .foregroundColor(.textPrimary)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: FDS.Icon.xs, weight: .semibold))
                    .foregroundColor(.ember)
            }
        }
        .buttonStyle(.plain)
        .forgeContentCard(padding: FDS.Spacing.md)
        .accessibilityLabel("Talk to ARIA about today's briefing")
    }

    private var fullBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: FDS.Spacing.sm) {
                ARIAIdentityMark(state: .idle, mood: .energized, size: 36, amplitude: 0.24)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: FDS.Spacing.xs) {
                        Text("ARIA")
                            .font(FDS.TypeScale.Dynamic.caption)
                            .foregroundColor(.ember)
                            .tracking(1.4)
                        Text("Briefing")
                            .font(FDS.TypeScale.Dynamic.micro)
                            .foregroundColor(.textTertiary)
                    }
                    Text(briefingKicker)
                        .font(ForgeFont.sans(11, relativeTo: .caption2))
                        .foregroundColor(.textTertiary)
                }

                Spacer()

                Button {
                    HomeInsightFlow.persistBriefing(fullBriefing)
                    store.openChat(with: HomeInsightFlow.voiceCheckInPrompt, voice: true)
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color.ember.opacity(0.15))
                            .frame(width: 36, height: 36)
                        Image(systemName: "mic.fill")
                            .font(.system(size: FDS.Icon.md))
                            .foregroundColor(.ember)
                    }
                    .overlay(Circle().stroke(Color.ember.opacity(0.35), lineWidth: 1))
                    // The circle stays 36 pt; the tap area is the full 44 pt.
                    .frame(minWidth: ForgeUX.minTap, minHeight: ForgeUX.minTap)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Talk to ARIA")
            }
            .padding(.bottom, FDS.Spacing.md)

            Button {
                store.openChat(with: HomeInsightFlow.continueAndPersist(briefing: fullBriefing), voice: false)
            } label: {
                HStack(alignment: .top, spacing: FDS.Spacing.md) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.ember)
                        .frame(width: 3)
                    Text(displayedText.isEmpty && !isTyping ? fullBriefing : displayedText)
                        .font(FDS.TypeScale.Dynamic.body)
                        .foregroundColor(.textPrimary)
                        .lineSpacing(4)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(FDS.Spacing.md)
                .background(Color.white.opacity(0.055))
                .clipShape(RoundedRectangle(cornerRadius: HomeMetrics.innerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: HomeMetrics.innerRadius, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("ARIA briefing: \(fullBriefing)")
            .padding(.bottom, FDS.Spacing.md)

            HStack(spacing: FDS.Spacing.sm) {
                briefingChip(icon: "message.fill", label: "Reply", emphasized: true) {
                    HomeInsightFlow.persistBriefing(fullBriefing)
                    store.openChat(with: HomeInsightFlow.replyPrompt, voice: false)
                }
                briefingChip(icon: themedPlanIcon, label: themedPlanLabel) {
                    HomeInsightFlow.persistBriefing(fullBriefing)
                    store.openChat(with: HomeInsightFlow.todayPlanPrompt, voice: false)
                }
                briefingChip(icon: "calendar", label: "Plan week") {
                    HomeInsightFlow.persistBriefing(fullBriefing)
                    store.openChat(with: HomeInsightFlow.weekPlanPrompt, voice: false)
                }
            }
        }
        .forgeContentCard()
        .homeEntrance(delay: 0.18)
        .onAppear {
            startTypewriterIfNeeded()
        }
        .onDisappear {
            typewriterTask?.cancel()
            typewriterTask = nil
        }
    }

    private var briefingKicker: String {
        "What I see today"
    }

    private var themedPlanLabel: String { "Today’s plan" }

    private var themedPlanIcon: String { "list.bullet.rectangle" }

    private func briefingChip(icon: String, label: String, emphasized: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            action()
        } label: {
            HStack(spacing: FDS.Spacing.xs) {
                Image(systemName: icon).font(.system(size: FDS.Icon.xxs, weight: .semibold))
                Text(label).font(FDS.TypeScale.Dynamic.caption)
            }
            .foregroundColor(emphasized ? .ember : .textSecondary)
            .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap)
            .padding(.vertical, FDS.Spacing.sm)
            .background(emphasized ? Color.ember.opacity(0.12) : Color.white.opacity(0.05))
            .clipShape(Capsule())
            .overlay(
                Capsule().stroke(emphasized ? Color.ember.opacity(0.28) : Color.white.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityHint("Opens a chat with ARIA about this")
    }

    private func startTypewriterIfNeeded() {
        typewriterTask?.cancel()
        typewriterTask = nil
        let defaults = UserDefaults.standard
        let already = defaults.string(forKey: "home.aria.lastTypewriterKey") == typewriterKey
        let text = fullBriefing

        if already || reduceMotion {
            displayedText = text
            isTyping = false
            return
        }

        defaults.set(typewriterKey, forKey: "home.aria.lastTypewriterKey")
        displayedText = ""
        isTyping = true
        typewriterTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            for ch in text {
                guard !Task.isCancelled else { return }
                displayedText.append(ch)
                let delayMs: Int = ch == " " ? 35 : (ch == "." ? 140 : 20)
                try? await Task.sleep(for: .milliseconds(delayMs))
            }
            guard !Task.isCancelled else { return }
            isTyping = false
        }
    }
}

@MainActor
enum HomeARIABriefingBuilder {
    static func build(store: AppStore) -> String {
        let context = store.makeTrainerContext()
        let theme = store.profile.userProfile.trainingTheme

        let facts = AriaSpeechFacts(
            sessionTitle: store.workout.todayWorkout?.name,
            themeLabel: theme.label
        )

        // Seed a few factual beats; voice engine varies delivery.
        let voiceCore = AriaVoiceEngine.speak(
            intent: .briefing,
            context: context,
            facts: facts,
            themeOverride: theme
        )

        // Candidates are ranked by how much they matter today, then the top two
        // are taken. Previously they were gated and shuffled by the readiness
        // score itself (`score % 3 == 0`, RNG seeded on `score &* 17`), which had
        // two bad consequences: whether ARIA mentioned your partner depended on
        // an unrelated number, and a genuinely urgent beat ("HRV is low at 38ms")
        // could lose a coin flip to filler ("Still aligned to strength"). It also
        // reshuffled the whole briefing whenever readiness moved a single point.
        var beats: [BriefingBeat] = []
        let life = context.lifeRead
        if let story = life.story, !story.isEmpty {
            let heavy = life.felt == "spent" || life.felt == "thin" || life.lastNightLate || life.lastNightDrinks >= 3
            beats.append(.init(text: story, priority: heavy ? .urgent : .timely))
        }

        // --- Decisive sleep coach: ARIA owns tonight's one Action · because…
        //     Same decision engine as Day / Tonight / Wake — never a tip carousel.
        let tonight = tonightDecision(store: store)
        let sleepMeasured = lastNightSleepMeasured(store: store)
        beats.append(.init(
            text: tonight.briefingBeat,
            priority: tonight.primary == .caffeineCutoff || tonight.softerWake ? .urgent : .timely
        ))

        // --- Readiness signals. A deficit outranks a confirmation. Spoken as a
        //     friend read — lifestyle language, not recovery theater.
        if sleepMeasured, store.health.readiness.sleepQuality < 60 {
            beats.append(.init(text: "Last night ran short of your need — keep today kind.", priority: .urgent))
        } else if sleepMeasured, store.health.readiness.sleepQuality >= 80, life.story == nil {
            beats.append(.init(text: "Last night's hours looked solid · stages est.", priority: .confirming))
        }
        if store.health.dailyMetrics.hrv > 0, life.story == nil {
            if store.health.dailyMetrics.hrv < 40 {
                beats.append(.init(text: "Your system's still catching up — don't add a hero day on top.", priority: .urgent))
            } else if store.health.dailyMetrics.hrv >= 50 {
                beats.append(.init(text: "Readiness is holding. You've got something to spend if you want it.", priority: .confirming))
            }
        }

        // --- Blocks today's action, so it ranks above passive observations.
        if store.workout.todayWorkout == nil {
            beats.append(.init(text: "No session yet — ask me what to train today.", priority: .blocking))
        }

        // --- Support context. The phase-specific line is time-sensitive and
        //     genuinely actionable; the generic nudge is not, so it sits low
        //     rather than being gated on `score % 3`.
        let cycleStore = MenstrualHealthStore.shared
        if let person = cycleStore.mostTimelyPerson {
            let who = person.displayName
            let phase = cycleStore.personSnapshots[person.id]?.phase ?? cycleStore.partnerSnapshot.phase
            let extra = cycleStore.consentedPeople.count > 1
                ? " · \(ForgePlural.count(cycleStore.consentedPeople.count, "person", plural: "people"))"
                : ""
            if phase == .menstruation || phase == .luteal {
                beats.append(.init(
                    text: person.role == .child
                        ? "\(who) may need the soft parent playbook today."
                        : "Keep \(who) in mind — \(phase.shortLabel.lowercased()) energy.",
                    priority: .timely))
            } else {
                beats.append(.init(text: "You're also looking out for \(who)\(extra). Ask me anytime.", priority: .ambient))
            }
        } else if store.profile.userProfile.gender == .male {
            beats.append(.init(text: "Partner or daughter to support? I can learn that context.", priority: .ambient))
        }

        let opsDigest = LifeOpsBoard.digest()
        if let ops = opsDigest.spokenLine {
            beats.append(.init(text: ops, priority: opsDigest.load == .heavy ? .urgent : .timely))
        }

        let conditions = store.profile.userProfile.lifestyleProfile.healthConstraints
        if !conditions.isEmpty {
            let dayLine = ForgeConditionAdaptation.line(
                domain: .dayToDay,
                conditions: conditions,
                freeform: store.profile.userProfile.lifestyleProfile.healthNote
            )
            if !dayLine.isEmpty {
                beats.append(.init(text: dayLine, priority: .timely))
            }
        }

        let hobby = store.predictiveCoachPicture().hobby
        if hobby.path == .restoreQuiet || hobby.path == .openGently {
            beats.append(.init(text: hobby.headline + ". " + hobby.windowLine, priority: .timely))
        }

        if let emotion = AriaContextStore.shared.context.lifestyleTags.first(where: { $0.hasPrefix("emotion:") && !$0.contains("about_other") }) {
            let raw = emotion.replacingOccurrences(of: "emotion:", with: "")
            if let need = AriaEmotionalNeed(rawValue: raw), need != .crisis {
                beats.append(.init(text: "Still holding space for \(need.label.lowercased()) if you need it.", priority: .timely))
            }
        }

        // --- Pure reassurance, carrying no new information. Kept so a quiet day
        //     still reads warm, but it can only appear when nothing outranks it.
        if let goal = store.profile.userProfile.fitnessGoals.first {
            beats.append(.init(text: "Still aligned to \(goal.label.lowercased()).", priority: .filler))
        }

        // Rank, then break ties on a seed that is stable for the whole day, so
        // repeated glances at Home read consistently instead of reshuffling.
        let daySeed = UInt64(abs(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970.rounded())) &+ 1
        var rng = AriaSeededRNG(seed: daySeed)
        let jittered = beats.map { (beat: $0, tie: rng.int(in: 0..<1000)) }
        let chosen = jittered
            .sorted { ($0.beat.priority.rawValue, $0.tie) > ($1.beat.priority.rawValue, $1.tie) }
            .prefix(2)
            .map { $0.beat.text }

        return ([voiceCore] + chosen).joined(separator: " ")
    }

    static func tonightDecision(store: AppStore) -> SleepTonightDecision {
        let last = SleepData.lastNight(in: store.health.sleepData)
        let feeling = last.flatMap { SleepFeelingStore.feeling(on: $0.date) }
        let asleep = Array(store.health.sleepData.map(\.totalHours).reversed())
        let stretch: Double = {
            guard !asleep.isEmpty else { return 0 }
            let need = CircadianRhythm.sleepNeedHours(fromAsleepHours: asleep)
            let byDate = SleepDebtMeter.uniquedNightsByDate(store.health.sleepData.map { ($0.date, $0.totalHours) })
            return SleepDebtMeter.make(
                nightsByDate: byDate,
                needHours: need,
                asleepHoursOldestFirst: asleep
            ).stretchHours
        }()
        return SleepTonightDecision.current(
            feeling: feeling,
            shortStretchHours: stretch,
            lowEnergyDay: store.health.readiness.overall < 60
        )
    }

    /// One candidate line, ranked by how much it matters today.
    private struct BriefingBeat {
        let text: String
        let priority: Priority

        /// Higher wins. The ordering encodes an editorial stance: a deficit you
        /// can act on beats a confirmation that things are fine, and anything
        /// concrete beats reassurance.
        enum Priority: Int {
            case filler     = 10   // true but carries no information
            case ambient    = 20   // a standing offer, not tied to today
            case confirming = 40   // a metric that looks good
            case timely     = 60   // relevant specifically today
            case blocking   = 80   // stops the user acting until resolved
            case urgent     = 100  // a deficit worth changing the plan over
        }
    }
}
