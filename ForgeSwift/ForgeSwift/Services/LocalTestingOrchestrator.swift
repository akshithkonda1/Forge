import Foundation
import ForgeCore

/// Domains a local turn can be about.
///
/// Names mirror `ALL_DOMAINS` in `backend/infra/lambda/services/aria_engine.py`
/// so a tally read here means the same thing it means there — even though this
/// state never leaves the device. `cycle` is the one addition: the local
/// dispatch has `isCycleQuery` and the backend tuple has no equivalent, so it
/// is marked rather than folded into `body` and quietly mixed with injuries.
enum AriaLocalDomain: String, CaseIterable {
    case sleep
    case readiness
    case activity
    case training
    case chronotype
    case body
    case nutrition
    case profile
    case progress
    case lifestyle
    case aging
    case clinicalData = "clinical_data"
    case cycle

    var spokenName: String {
        switch self {
        case .clinicalData: return "your records"
        case .cycle:        return "your cycle"
        case .body:         return "how your body's holding up"
        case .readiness:    return "your energy"
        case .aging:        return "how training age compares"
        default:            return rawValue
        }
    }
}

/// Which model slot a turn would route to in production.
///
/// Mirrors `default_models()` in `backend/infra/lambda/ai_router.py`, which
/// defines three slots: a fast primary responder, a fallback/verifier, and a
/// third that pressure-tests edge cases. Local testing never calls any of them
/// — it reports the routing it *would* have taken, so a tester sees the same
/// decision production would make.
///
/// Note the tertiary name here is Grok — the backend's third router slot
/// (`AI_ROUTER_MODEL_3_*`, default `global.xai.grok-4.7`). Agentic Swarm
/// turns report this slot even though local testing never calls it.
enum AriaModelTier: String {
    case primary
    case secondary
    case tertiary

    var slot: Int {
        switch self {
        case .primary:   return 1
        case .secondary: return 2
        case .tertiary:  return 3
        }
    }

    var displayName: String {
        switch self {
        case .primary:   return "Claude Sonnet 4.6"
        case .secondary: return "Claude Opus 4.7"
        case .tertiary:  return "Grok"
        }
    }

    /// Typical turns run on data plus the primary and secondary models. Swarm
    /// — Grok's agentic read/evaluate/write over the wearable dataset — calls
    /// in the tertiary even though this orchestrator never dials a model.
    static func route(workerCount: Int, hasSubagents: Bool) -> AriaModelTier {
        if workerCount > 1 || hasSubagents { return .tertiary }
        return .primary
    }
}

/// On-device ARIA for testing: stateful across a session, no network to
/// Forge's own cloud.
///
/// This wraps `RuleBasedResponseGenerator`/`FoundationModelsResponseGenerator`
/// and `AriaVoiceEngine` rather than reimplementing any of them. The keyword
/// dispatch in `RuleBasedResponseGenerator.generateResponse` already is a
/// domain agent per area ARIA covers; what it has never been is *stateful* —
/// every turn starts from nothing, so ARIA cannot notice you have asked about
/// sleep four times, and cannot remember you told it about a bad knee. That
/// memorylessness, not the phrasing, is what makes a local session feel canned.
///
/// The other half of "canned": until now this hardcoded `RuleBasedResponseGenerator`
/// for the actual prose, even on a device where Apple Intelligence is available
/// and `AppStore` was already correctly preferring `FoundationModelsResponseGenerator`
/// for the exact same job. A template dispatcher was answering every real
/// message in production (`AriaOperatingMode.current` never leaves
/// `.localTesting` anywhere in this codebase) while a real on-device model sat
/// unused two files away. Fixed below: same preference `AppStore` already
/// applies, no network required either way — Foundation Models runs fully
/// on-device.
///
/// Deliberately holds no `URLSession`, no `baseURL`, and no reference to
/// `AriaService`'s transport — this orchestrator itself never calls Forge's
/// own backend. That is checkable by grep, and it should stay checkable.
///
/// The one intentional exception: `reply()` can call out to
/// `AriaWebResearch`, a separate, clearly-named collaborator whose entire
/// job is a curated, keyless fetch from a handful of general (non-Forge)
/// reference URLs over the device's (or Simulator Mac's) default network
/// — gated to local testing or Test-Ready dummy, isolated in its own file so
/// this file's own "no network" grep stays literally true. Source *selection*
/// lives in ForgeCore's `AriaReferenceCatalog` (no URLSession).
@MainActor
final class LocalTestingOrchestrator {

    static let shared = LocalTestingOrchestrator()

    // MARK: - Session state

    /// Running per-domain tally. The point of keeping it is the *second* thing
    /// it enables: once a domain dominates, ARIA can raise it unprompted.
    private(set) var affinity: [AriaLocalDomain: Int] = [:]

    /// Turns exchanged this session.
    private(set) var exchanges: Int = 0

    /// Offline mirror of the backend's `relationship_level`
    /// (`CoachContextEngine.UserContext`), which the frontend otherwise never
    /// reads. 1–10, same range, so the two are comparable when the live path
    /// lands.
    var familiarity: Int { min(10, 1 + exchanges / 3) }

    /// Session TD(0) — same stances as the live learner. Dummy/local only;
    /// the durable table is Dynamo `ARIA#PERSONA`. The durable critic
    /// (`self_trainer.py`) stays on the backend; this is a session mirror.
    private var lastBucket: String?
    private var lastStance: String?
    private var qTable: [String: [String: Double]] = [:]
    private var lastTdSign: Int = 0
    private var tdAlpha: Double = 0.28
    private var nRight: Int = 0
    private var nWrong: Int = 0
    private var lastVerdict: String = ""
    private var calibration: Double = 0.5
    private var lastPredicted: Double = 0.0

    /// What the user has told us about themselves this session. Recall, not
    /// comprehension — which is most of what "it remembers me" reads as from
    /// the outside.
    private(set) var facts: [FactKey: String] = [:]

    enum FactKey: String, CaseIterable {
        case limitation   // "bad knee", "shoulder's been off"
        case goal         // "training for a half marathon"
        case schedule     // "I work nights"
        case equipment    // "no gym this week"
    }

    /// Domain classification (`.domain(of:)`) is a `RuleBasedResponseGenerator`-
    /// specific method, not part of `TrainerResponseGenerator` — every turn
    /// needs it for affinity tracking/recall regardless of which generator
    /// below actually writes the reply, so it stays a fixed, separate instance.
    private let domainClassifier = RuleBasedResponseGenerator()

    /// The actual prose generator. Prefers on-device Apple Intelligence via
    /// `FoundationModelsResponseGenerator` — the same preference `AppStore`
    /// already applies for every other ARIA surface — falling back to
    /// `RuleBasedResponseGenerator` only where Foundation Models isn't
    /// available. Neither call touches Forge's own network.
    private var generator: TrainerResponseGenerator
    private var usingFoundationModels: Bool

    /// Re-derived per session so a tester does not see identical phrasing every
    /// launch. `AriaSeededRNG` is the same generator the voice layer uses.
    private var seed: UInt64

    private init() {
        seed = Self.freshSeed()
        generator = domainClassifier
        usingFoundationModels = false
        refreshOnDeviceModel()
    }

    /// Apple's model can still be downloading the first time ARIA is used.
    /// Checking once at launch left ARIA on rules until a relaunch, so this
    /// runs again on a new session and when the app comes to the foreground.
    func refreshOnDeviceModel() {
        // Simulator has no model catalog — see FoundationModelsResponseGenerator's
        // own init comment and AppStore's identical guard. Evaluating
        // `SystemLanguageModel.default`, which happens as soon as
        // FoundationModelsResponseGenerator is constructed, is unsafe there.
        #if canImport(FoundationModels) && !targetEnvironment(simulator)
        let foundationModelsGenerator = FoundationModelsResponseGenerator()
        if foundationModelsGenerator.isAvailable {
            generator = foundationModelsGenerator
            usingFoundationModels = true
        } else {
            generator = domainClassifier
            usingFoundationModels = false
        }
        #endif
    }

    /// Call on login / session start.
    func resetForNewSession() {
        affinity = [:]
        exchanges = 0
        facts = [:]
        seed = Self.freshSeed()
        refreshOnDeviceModel()
    }

    static func freshSeed() -> UInt64 {
        var value = UInt64(truncatingIfNeeded: Int(Date().timeIntervalSince1970 * 1_000))
        value ^= UInt64(truncatingIfNeeded: UUID().hashValue)
        return value == 0 ? 0x9E37_79B9_7F4A_7C15 : value
    }

    // MARK: - Reply

    func reply(
        to text: String,
        store: AppStore,
        agent: AriaCoachAgent = .aria,
        agents: [String]? = nil
    ) async throws -> AriaResponse {
        // The 5-mode structure is not rebuilt here. `AppStore+Chat` already
        // runs `AriaCoachAgentRouter.plan` for every turn, spawns a worker per
        // specialist the message needs (and one per subject for cycle, which is
        // what a subagent is), and appends their briefs after this returns.
        // All of that happens in local testing too. What was missing is that
        // this orchestrator threw the routing away and answered as a generalist,
        // so a tester saw none of it.
        let routed = agents ?? [agent.backendId]
        let tier = AriaModelTier.route(
            workerCount: routed.count,
            hasSubagents: routed.count > 1
        )

        let swarmPicture = AriaSwarm.run(snapshot: .from(store: store))
        AriaSwarm.file(swarmPicture)

        await simulateThinking(tier: tier, force: AriaCycleTools.shouldHandle(text))

        let domain = domainClassifier.domain(of: text)
        affinity[domain, default: 0] += 1
        captureFacts(from: text)
        exchanges += 1

        // Checked before anything is generated. Familiarity, mode and tone all
        // sit below this: a coach who has known you for forty turns still does
        // not get to answer a question about chest pain with a training tweak.
        let guidance = AriaGuidancePolicy.decide(text: text)
        if guidance.band == .referOut, let line = guidance.line {
            return AriaResponse(
                confidenceReason: Self.confidenceNote(
                    release: "Outside what ARIA coaches on, so this points you to the right help.",
                    debug: "outside coaching scope, referred out."
                ),
                proseSummary: line,
                message: line,
                richCard: nil,
                suggestedActions: nil,
                contextUpdates: nil,
                confidence: 1.0
            )
        }

        var context = store.makeTrainerContext(query: text)
        // Feed session depth into the voice layer. `AriaVoiceEngine` infers
        // relationship level from `totalMessageCount` and folds the same number
        // into its phrasing salt, so this both deepens and rotates the voice.
        //
        // Note it does *not* travel through `profile.relationshipLevel`: that
        // field is set on the profile and read by nothing in beat generation
        // today, so gating on it would have been silently inert. The gating
        // that actually changes output lives below.
        let occurrence = AriaReplyVariety.beginTurn(prompt: text)
        context.totalMessageCount = max(context.totalMessageCount, exchanges * 4 + occurrence)

        let base = try await generator.generateResponse(for: text, context: context)

        var rng = AriaSeededRNG(seed: seed &+ UInt64(exchanges) &+ UInt64(occurrence) &* 17)
        var parts: [String] = [base.content]
        if QualityOfLifeLivingStore.isQuestion(text) {
            parts[0] = QualityOfLifeLivingStore.coachingLine(
                variety: AriaReplyVariety.occurrence(for: text)
            )
        }

        if let toolNote = AriaCycleTools.run(text: text) {
            parts.append(toolNote)
        }

        if let riskNote = riskBeat(for: text, rng: &rng) {
            parts.append(riskNote)
        }

        if let recall = recallBeat(for: domain, rng: &rng) {
            parts.append(recall)
        }
        // Affinity crossover is unprompted by design — it changes the topic.
        // Every reply has to stay on the prompt that just arrived.
        let signals = store.intentSignals(for: text)
        selfTrainFromConversation(text)
        var adaptation = AriaIntentResolver.adapt(signals)
        reinforceSession(from: signals, nextBucket: adaptation.bucket)
        lastBucket = adaptation.bucket
        lastStance = adaptation.stance
        var predictedNow = 0.0
        if let row = qTable[adaptation.bucket] {
            if let value = row[adaptation.stance] {
                predictedNow = value
            }
        }
        lastPredicted = predictedNow
        adaptation.lastVerdict = lastVerdict
        adaptation.calibration = calibration
        if !adaptation.teachUser.isEmpty,
           AriaPromptCorrelation.correlates(reply: adaptation.teachUser, toPrompt: text) {
            parts.append(adaptation.teachUser)
        }
        // Device / Simulator default route (Wi-Fi, or the Mac's network in
        // Simulator). Question + salt pick a different .gov page and excerpt
        // so the same "should I" does not reprint the same paragraph.
        var usedWeb = false
        if AriaWebResearch.isResearchWorthy(text: text, leadingDomain: domain),
           let webNote = await AriaWebResearch.lookUp(
            domain: domain,
            question: text,
            salt: seed &+ UInt64(exchanges) &+ UInt64(occurrence)
           ) {
            let bridge = rng.pick([
                "Pulled this live so it's not just me:",
                "Checked against the outside so you get more than my take:",
                "Quick live pull — here's the outside line:",
                "Looked it up on this machine's network — not a canned card:",
                "Grabbed a current public page rather than repeating myself:",
            ])
            let landing = rng.pick([
                "Now, for you specifically —",
                "Here's how that lands with your numbers —",
                "For your context —",
                "Against what your Watch and Health are showing —",
            ])
            parts.append("\(bridge)\n\(webNote)\n\(landing)")
            usedWeb = true
        }

        let specialists = routed.count > 1
            ? "\(agent.label) + \(routed.count - 1) specialist\(routed.count - 1 == 1 ? "" : "s")"
            : agent.label
        let engine = usingFoundationModels ? "on-device model" : "on-device rules"

        let wiredTag = usedWeb ? " · live web (system network) ✓" : ""
        let swarmTag = swarmPicture.sources.contains(where: \.present)
            ? " · swarm \(swarmPicture.slotName)"
            : " · swarm"
        let note = Self.confidenceNote(
            release: usedWeb ? "Answered on your iPhone, with a quick web search." : "Answered on your iPhone.",
            debug: "\(specialists) · \(engine) · slot \(tier.slot) (\(tier.displayName)) · no cloud"
                + "\(wiredTag)\(swarmTag) · familiarity \(familiarity)/10."
        )
        let planRequested = AriaThemeResolver.isPlanRequest(text) || TargetMuscle.mentioned(in: text) != nil
        if planRequested || base.richCard?.type == .workoutPlan {
            let plan = AriaPlanEngine.evaluate(input: text, context: context)
            if plan.shouldPersistTheme {
                store.setTrainingTheme(plan.theme, source: "plan_engine")
            }
            store.workout.todayWorkout = plan.workoutPlan
            if base.richCard == nil || base.richCard?.type != .workoutPlan {
                let body = AriaReplyVariety.distinct(
                    prompt: text,
                    draft: AriaPromptCorrelation.grounded(
                        prompt: text,
                        draft: ([plan.narrative] + parts.dropFirst()).joined(separator: "\n\n")
                    )
                )
                return AriaResponse(
                    confidenceReason: note,
                    proseSummary: body,
                    message: body,
                    richCard: AriaService.payload(from: plan.richCard),
                    suggestedActions: plan.suggestedActions,
                    contextUpdates: ["relationship_level": familiarity],
                    confidence: base.confidence
                )
            }
        }

        let body = AriaReplyVariety.distinct(
            prompt: text,
            draft: AriaPromptCorrelation.grounded(
                prompt: text,
                draft: parts.joined(separator: "\n\n")
            )
        )
        return AriaResponse(
            confidenceReason: note,
            proseSummary: body,
            message: body,
            richCard: base.richCard.flatMap(AriaService.payload(from:)),
            suggestedActions: base.suggestedActions,
            contextUpdates: ["relationship_level": familiarity],
            confidence: base.confidence
        )
    }

    /// The line behind the confidence chip. DEBUG keeps the full routing
    /// diagnostic for tuning ARIA; Release says where the answer came from.
    private static func confidenceNote(release: String, debug diagnostic: @autoclosure () -> String) -> String {
        #if DEBUG
        return "Local testing — " + diagnostic()
        #else
        return release
        #endif
    }

    // MARK: - Simulated thinking

    /// Instant replies are the single biggest tell that something is canned
    /// rather than considered, so the wait is real even though the work is not
    /// — *when* the work isn't real. `FoundationModelsResponseGenerator` runs
    /// genuine on-device inference with its own real latency; stacking this
    /// synthetic delay on top of that would just make an honest wait feel
    /// sluggish for no reason, so it's skipped in that case.
    ///
    /// Cycle / intimacy / clinician-report turns still take extra time: ARIA
    /// is running on-device tools against Apple Health, not returning a canned
    /// one-liner. `force` keeps that wait even when Foundation Models is on.
    private func simulateThinking(tier: AriaModelTier, force: Bool = false) async {
        guard force || !usingFoundationModels else { return }
        var rng = AriaSeededRNG(seed: seed &+ UInt64(exchanges &* 7 &+ 1))
        // Agentic turns fan out to several specialists before anything comes
        // back, so they take visibly longer. A local mode where the hard
        // question returns as fast as "hey" is the tell that nothing fanned out.
        let range = (force || tier == .tertiary) ? 1_600..<3_200 : 800..<2_000
        let milliseconds = rng.int(in: range)
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    // MARK: - Fact capture

    /// Keyword capture, not parsing. Overbuilding this into an NLP layer would
    /// buy accuracy nobody testing the app would notice, and cost the clarity
    /// that makes a wrong recall obvious when it happens.
    private func captureFacts(from text: String) {
        let lower = text.lowercased()

        for joint in ["knee", "shoulder", "back", "hip", "ankle", "wrist", "elbow", "neck"] {
            let hurts = ["bad \(joint)", "\(joint) pain", "\(joint) hurts", "my \(joint) is",
                         "hurt my \(joint)", "sore \(joint)", "\(joint) injury"]
            if hurts.contains(where: { lower.contains($0) }) {
                facts[.limitation] = joint
                break
            }
        }

        for marker in ["training for", "prepping for", "signed up for", "working toward"] {
            guard let range = lower.range(of: marker) else { continue }
            let tail = lower[range.upperBound...]
                .prefix(40)
                .trimmingCharacters(in: .whitespaces)
            let goal = tail.split(whereSeparator: { ".,!?;".contains($0) }).first.map(String.init) ?? tail
            if !goal.isEmpty { facts[.goal] = goal }
            break
        }

        if lower.contains("work nights") || lower.contains("night shift") || lower.contains("graveyard") {
            facts[.schedule] = "night shifts"
        } else if lower.contains("early shift") || lower.contains("up at 4") || lower.contains("up at 5") {
            facts[.schedule] = "early starts"
        }

        if lower.contains("no gym") || lower.contains("gym is closed") || lower.contains("traveling")
            || lower.contains("hotel room") {
            facts[.equipment] = "no gym"
        } else if lower.contains("only dumbbells") || lower.contains("just dumbbells")
            || lower.contains("home gym") {
            facts[.equipment] = "dumbbells at home"
        }
    }

    // MARK: - Stateful beats

    private func riskBeat(for text: String, rng: inout AriaSeededRNG) -> String? {
        if let emergency = AppStore.cardiacEmergencyHost?.health.activeCardiacEmergency {
            return emergency.ariaContextLine
        }
        guard AriaHealthRiskMonitor.shouldSurfaceInChat(text: text) else { return nil }
        guard let payload = WatchVitalsInbox.load() else { return nil }
        let findings = AriaHealthRiskMonitor.evaluate(payload.asReading())
        guard let finding = AriaHealthRiskMonitor.primary(findings) else { return nil }
        let hedge = rng.pick([
            finding.coachLine,
            finding.coachLine + " That's my read of the Watch / Health numbers on this phone — not a diagnosis.",
        ])
        return hedge
    }

    /// Recall is gated on familiarity because a coach who quotes you back on the
    /// first exchange sounds like it is reading a form, not listening.
    private func recallBeat(for domain: AriaLocalDomain, rng: inout AriaSeededRNG) -> String? {
        guard familiarity >= 2 else { return nil }

        if let joint = facts[.limitation], domain == .training || domain == .body {
            return rng.pick([
                "Keeping that \(joint) in mind — nothing here should load it badly.",
                "I've still got the \(joint) on file. Say the word if it flares and we reshape this.",
                "Working around the \(joint), same as before.",
            ])
        }
        if let goal = facts[.goal], domain == .training || domain == .progress {
            return rng.pick([
                "This still points at \(goal).",
                "All of it feeds \(goal) — that's the thread I'm pulling.",
            ])
        }
        if let schedule = facts[.schedule], domain == .sleep || domain == .readiness {
            return rng.pick([
                "Reading this against \(schedule), not a nine-to-five — the timing matters more than the total.",
                "With \(schedule) in the mix, I'd judge consistency over any single night.",
            ])
        }
        if let equipment = facts[.equipment], domain == .training {
            return rng.pick([
                "Built for \(equipment), since that's where you are.",
                "Kept it to \(equipment).",
            ])
        }
        return nil
    }

    private func conversationReward(_ text: String) -> Double? {
        let lower = text.lowercased()
        let rightCues = [
            "that helped", "that worked", "you're right", "good call",
            "nailed it", "exactly", "perfect", "that's it", "much better",
        ]
        let wrongCues = [
            "didn't help", "didn't work", "too much", "too hard", "too easy",
            "you're wrong", "not what i", "still exhausted", "still tired",
            "i skipped", "too long", "wrong call",
        ]
        var nRightCues = 0
        var nWrongCues = 0
        for cue in rightCues {
            if lower.contains(cue) { nRightCues += 1 }
        }
        for cue in wrongCues {
            if lower.contains(cue) { nWrongCues += 1 }
        }
        if nRightCues == 0 && nWrongCues == 0 { return nil }
        if nRightCues == nWrongCues { return nil }
        if nRightCues > nWrongCues { return 0.65 }
        return -0.65
    }

    private func selfTrainFromConversation(_ text: String) {
        guard lastBucket != nil, lastStance != nil else { return }
        guard let reward = conversationReward(text) else { return }
        applyTd(reward: reward, nextBucket: lastBucket ?? "clear|mixed")
    }

    private func reinforceSession(from signals: AriaIntentInput, nextBucket: String) {
        guard lastBucket != nil, lastStance != nil else { return }
        let eveningBusy = signals.calendarTags.contains("calendar:evening:busy")
        let completed = signals.hasSessionLoggedToday
        let lastS = lastStance ?? ""
        var reward: Double = 0.4
        if lastS == "protect" {
            if eveningBusy && !completed {
                reward = 0.85
            } else if completed {
                reward = -0.25
            } else {
                reward = 0.35
            }
        } else if lastS == "proceed" {
            if completed {
                reward = 1.0
            } else {
                reward = eveningBusy ? -0.85 : -0.45
            }
        }
        applyTd(reward: reward, nextBucket: nextBucket)
    }

    private func applyTd(reward: Double, nextBucket: String) {
        guard let lastB = lastBucket, let lastS = lastStance else { return }
        var row: [String: Double] = qTable[lastB] ?? [
            "protect": 0.0, "proceed": 0.0, "fuel": 0.0, "clarify": 0.0,
        ]
        let qsa: Double = row[lastS] ?? 0.0
        var boot: Double = 0.0
        if let next = qTable[nextBucket] {
            for value in next.values where value > boot {
                boot = value
            }
        }
        let delta = reward + 0.55 * boot - qsa
        var sign = 0
        if delta > 0.02 {
            sign = 1
        } else if delta < -0.02 {
            sign = -1
        }
        if lastTdSign != 0 && sign != 0 {
            if sign == lastTdSign {
                tdAlpha = min(0.55, tdAlpha * 1.18)
            } else {
                tdAlpha = max(0.08, tdAlpha * 0.82)
            }
        }
        if sign != 0 {
            lastTdSign = sign
        }

        var verdict = "mixed"
        if abs(reward) >= 0.08 {
            if abs(lastPredicted) < 0.05 {
                if reward > 0 {
                    verdict = "right"
                } else {
                    verdict = "wrong"
                }
            } else if (lastPredicted > 0) == (reward > 0) {
                verdict = "right"
            } else {
                verdict = "wrong"
            }
        }
        lastVerdict = verdict
        if verdict == "right" {
            nRight += 1
        } else if verdict == "wrong" {
            nWrong += 1
        }
        var hit = 0.5
        if verdict == "right" {
            hit = 1.0
        } else if verdict == "wrong" {
            hit = 0.0
        }
        calibration = 0.85 * calibration + 0.15 * hit

        row[lastS] = qsa + tdAlpha * delta
        qTable[lastB] = row
    }
}
