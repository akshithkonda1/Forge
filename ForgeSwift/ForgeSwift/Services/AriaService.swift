import Foundation
import ForgeCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Layer 1 bridge — talks to ARIA backend with graceful local fallback.
@MainActor
final class AriaService: ObservableObject {
    static let shared = AriaService()

    @Published private(set) var isLocalFallback = false
    /// Tester session on the SimRunner dummy path — never a production instance.
    @Published private(set) var isTestReady = false
    /// Set when the backend answered with a failure the user should know about —
    /// signed out, server error, rate limited. Nil when Forge is simply
    /// unreachable, because that is what offline mode is already saying.
    @Published private(set) var lastRemoteError: String?

    var baseURL: URL {
        if let saved = UserDefaults.standard.string(forKey: Self.baseURLKey),
           let url = URL(string: saved), !saved.isEmpty {
            return url
        }
        return ForgeAuthClient.shared.config.apiBaseURL
    }

    /// Continue-as-tester / Device Hub / dummy-offline stays on the Dummy
    /// orchestra — same idea as SimRunner: no production ARIA instance, no
    /// Bedrock. This is the path for tuning ARIA before live AI.
    static var shouldUseTestReadyDummy: Bool {
        // Production build: the Dummy is compiled out, so tester mode is too.
        guard AriaDummyOrchestra.isCompiledIn else { return false }
        // XCTest sets the same simulator env as a Device Hub Run, and Debug
        // falls back to loopback. Either one would seed the fake pack on a
        // delay and clobber the store the test configured.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return false
        }
        if AriaOperatingMode.hasOverride {
            return AriaOperatingMode.current.isDummy
        }
        let client = ForgeAuthClient.shared
        guard client.canUseDevOverride else { return false }
        if client.session?.mode == .devOverride { return true }
        if client.config.environment.lowercased() == "dummy" { return true }
        // Device Hub / loopback: don't wait on a tester tap or a Mac localhost.
        return ForgeAuthPolicy.isXcodeDeviceHubLaunch || client.config.apiIsLoopback
    }

    private static let baseURLKey = "forge.api.baseURL"
    private let contextStore = AriaContextStore.shared

    private init() {}

    func setBaseURL(_ urlString: String) {
        UserDefaults.standard.set(urlString, forKey: Self.baseURLKey)
        WatchAriaConfigBridge.sync()
    }

    func sendMessage(
        _ text: String,
        store: AppStore,
        localGenerator: TrainerResponseGenerator,
        voiceMode: Bool = false,
        mode: String? = nil,
        agent: AriaCoachAgent = .aria,
        agents: [String]? = nil
    ) async throws -> AriaResponse {
        // Every turn is measured here, once, whichever path answers: route,
        // outcome and latency go to ReliabilityLog (outcome metadata only,
        // never the message), and the turn is one `ariaTurn` signpost.
        let trace = AriaTurnTrace(surface: mode == "insight" ? .insight : .chat)
        let span = ForgePerf.begin("ariaTurn", category: .aria)
        defer { span.end() }
        do {
            let reply = try await respond(
                to: text,
                store: store,
                localGenerator: localGenerator,
                voiceMode: voiceMode,
                mode: mode,
                agent: agent,
                agents: agents,
                trace: trace
            )
            trace.finish()
            return reply
        } catch {
            trace.finish(throwing: error)
            throw error
        }
    }

    private func respond(
        to text: String,
        store: AppStore,
        localGenerator: TrainerResponseGenerator,
        voiceMode: Bool,
        mode: String?,
        agent: AriaCoachAgent,
        agents: [String]?,
        trace: AriaTurnTrace
    ) async throws -> AriaResponse {
        let isInsight = mode == "insight"

        // Safety first, on every path — Dummy, Local testing, Live, and the
        // offline fallback — decided on this iPhone with the backend's own
        // classifier (ForgeCore AriaSafetyTriage mirrors guidance.py), so a
        // 911 or triage turn never waits on the network, the medication
        // catalog, or HealthKit, and never reaches a coach.
        // The pending triage question rides along, so "yes" / "no" resolves
        // case by case. Plain refer-out keeps each path's own wording.
        if !isInsight, let decision = safetyDecision(for: text, store: store) {
            lastRemoteError = nil
            trace.route = .safety
            return Self.safetyResponse(decision)
        }

        // "Run locally Jan 7 to 10, I'm camping": propose, confirm, plan.
        // After safety, so a 911 turn is never mistaken for a trip.
        if !isInsight, let offline = await offlineIntentResponse(for: text) {
            lastRemoteError = nil
            trace.route = .onDeviceRules
            return offline
        }

        let reply = try await routeMessage(
            text,
            store: store,
            localGenerator: localGenerator,
            voiceMode: voiceMode,
            mode: mode,
            agent: agent,
            agents: agents,
            trace: trace
        )
        return isInsight ? reply : Self.withCareLine(reply, for: text)
    }

    /// The on-device 911 / triage decision for a chat turn, or nil for
    /// ordinary coaching. Plain refer-out keeps each path's own wording.
    func safetyDecision(for text: String, store: AppStore) -> AriaSafetyDecision? {
        if let emergency = store.health.activeCardiacEmergency {
            return AriaCardiacEmergencyEvaluator.safetyDecision(
                for: emergency,
                relationshipLevel: contextStore.context.relationshipLevel
            )
        }
        guard let decision = AriaSafetyTriage.assess(
            text,
            triageTopic: store.pendingTriageTopic,
            relationshipLevel: contextStore.context.relationshipLevel
        ), decision.band != AriaSafetyBand.referOut || decision.safety != nil
            || AriaSafetyTriage.isEatingDisorderMessage(text) else {
            return nil
        }
        return decision
    }

    /// Whether this turn is a safety turn. Voice uses it to keep the
    /// conversation on this iPhone's own voice instead of the live agent.
    func decidesSafetyOnDevice(_ text: String, store: AppStore) -> Bool {
        safetyDecision(for: text, store: store) != nil
    }

    /// Dummy, Local testing, Live, or the offline fallback — whichever this
    /// build and mode choose. `sendMessage` has already decided safety.
    private func routeMessage(
        _ text: String,
        store: AppStore,
        localGenerator: TrainerResponseGenerator,
        voiceMode: Bool,
        mode: String?,
        agent: AriaCoachAgent,
        agents: [String]?,
        trace: AriaTurnTrace
    ) async throws -> AriaResponse {
        let isInsight = mode == "insight"

        // Catalog must exist before ARIA resolves brand/generic/archetype.
        await MedicationPharmacy.prepare()
        // Full chat may read structured records. Lifestyle cards must not.
        if !isInsight, HealthKitManager.shared.hasStructuredRecordsAccess {
            _ = await HealthKitManager.shared.fetchClinicalRecordsSummary()
        }
        let domainContext = contextStore.buildARIAContext(from: store, query: text)

        // Device Hub / dummy-offline / tester: deterministic Dummy orchestra
        // first — never Bedrock. Required so we can tune ARIA without AI.
        // Instantaneous live grounding: pull latest on-device samples into
        // AppStore + the stream before Dummy speaks, so replies use data
        // that is already there instead of inventing vitals. Reached only
        // through AriaDummyOrchestra, which is nil in a production build.
        if Self.shouldUseTestReadyDummy || AriaOperatingMode.current.isDummy,
           let dummy = AriaDummyOrchestra.provider {
            trace.route = .dummy
            await store.refreshMetricsForAriaTurn()
            isTestReady = true
            isLocalFallback = true
            lastRemoteError = nil
            // Increment occurrence once, then generate twice with that frozen
            // count. Side effects (ledger, reminders, variety write) wait until
            // the two answers match — a repeat prompt must not look like a drop.
            _ = AriaReplyVariety.beginTurn(prompt: text)
            let first = await dummy.reply(
                text: text,
                store: store,
                agent: agent,
                agents: agents,
                replay: true
            )
            let replay = await dummy.reply(
                text: text,
                store: store,
                agent: agent,
                agents: agents,
                replay: true
            )
            if PromptGuard.passes(
                firstRecommendation: first.recommendation,
                secondRecommendation: replay.recommendation,
                firstResponseType: first.responseType,
                secondResponseType: replay.responseType,
                firstConfidence: first.confidence,
                secondConfidence: replay.confidence
            ) {
                dummy.seal(first, prompt: text, store: store)
                return first
            }
            // No evidence, or the claim cannot replay — estimate, do not
            // assert the claim or its reverse, and do not drop the turn.
            var estimated = first
            estimated.speakEstimate()
            dummy.seal(estimated, prompt: text, store: store)
            return estimated
        }

        // Chosen local-testing mode (not Dummy). Honest offline badge.
        if AriaOperatingMode.current.isLocalTesting {
            trace.route = Self.onDeviceModelIsAvailable ? .onDeviceModel : .onDeviceRules
            await store.refreshMetricsForAriaTurn()
            isTestReady = false
            isLocalFallback = true
            lastRemoteError = nil
            let local = try await LocalTestingOrchestrator.shared.reply(
                to: text,
                store: store,
                agent: agent,
                agents: agents
            )
            return isInsight ? local : withOfflinePlan(local, store: store, reason: nil)
        }
        isTestReady = false
        trace.route = .cloud

        // Claude / Grok may run off-device. The HealthKit ledger does not.
        // Wearable samples (Oura, Garmin, Watch, Cycle) were already read on
        // this iPhone; the remote model gets the user message, not the warehouse.
        let remoteContext = AriaOnDeviceHealthPolicy.strippedForRemoteInference(domainContext)
        let request = AriaChatRequest(
            userId: contextStore.context.userId,
            message: text,
            context: remoteContext,
            recentMetrics: nil,
            permissions: DataPermissionsStore.shared.payloadIfRestricted(),
            voiceMode: voiceMode || store.chat.ariaVoiceMode,
            mode: mode,
            agent: agent.backendId,
            agents: agents,
            cardiacEmergency: store.health.activeCardiacEmergency != nil,
            cardiacEmergencyKind: store.health.activeCardiacEmergency?.kind.rawValue
        )

        // Deliberately not `try?`. A transport failure means the user is
        // offline and local generation is the best available answer; a 401 or a
        // 500 is Forge's problem, and dressing it as a coaching reply is how it
        // stays invisible. The two get different treatment below.
        var remoteFailure: ForgeAPI.Failure?
        var remoteResponse: AriaResponse?
        do {
            remoteResponse = try await postChat(request)
        } catch let failure as ForgeAPI.Failure {
            remoteFailure = failure
        } catch {
            remoteFailure = .transport(error)
        }

        if let remote = remoteResponse {
            isLocalFallback = false
            lastRemoteError = nil
            AriaConnectivity.shared.markReachable()
            Task { await self.sendOfflineRecapIfDue() }
            if let updates = remote.contextUpdates {
                contextStore.applyUpdates(updates)
            }
            var response = remote
            store.handleCardiacEmergencyResponse(response)
            if response.memoryReference == nil {
                response.memoryReference = contextStore.memoryReference(for: text)
            }
            // Backend prose without a card still gets a concrete themed plan card.
            if AriaThemeResolver.isPlanRequest(text), response.richCard == nil {
                let plan = AriaPlanEngine.evaluate(input: text, context: store.makeTrainerContext(query: text))
                if plan.shouldPersistTheme {
                    store.setTrainingTheme(plan.theme, source: "chat")
                }
                store.workout.todayWorkout = plan.workoutPlan
                response.richCard = Self.payload(from: plan.richCard)
                if response.suggestedActions == nil {
                    response.suggestedActions = plan.suggestedActions
                }
                // Prefer engine narrative when the remote reply is thin.
                if response.message.count < 80 {
                    response.message = plan.narrative
                }
            }
            return response
        }

        // Surface anything that is not "you are offline". The banner is the
        // only thing standing between a broken deployment and a product that
        // looks like it works.
        if remoteFailure?.isAriaPaused == true {
            lastRemoteError = AriaPaused.line
        } else {
            lastRemoteError = (remoteFailure?.deservesOfflineFallback == false)
                ? remoteFailure?.userMessage
                : nil
        }

        // The person still gets an on-device answer, but the cloud path
        // failed: the reliability log counts it as a fallback, not a success.
        trace.fallback = remoteFailure.map { AriaReliabilityClassifier.classify($0) }
            ?? ReliabilityError(kind: .unknown)
        isLocalFallback = true
        // Transport failure or a sign-in that couldn't reach the network —
        // the same cases that already earn the offline fallback — minus a
        // pause, which is Forge choosing to stop, not lost signal.
        let lostSignal = remoteFailure?.deservesOfflineFallback == true && remoteFailure?.isAriaPaused != true
        if lostSignal {
            // Signal dropped mid-turn. Say so, and send the next turns
            // straight to this phone instead of waiting on the network again.
            AriaConnectivity.shared.markUnreachable()
            AriaOperatingMode.refresh()
        }
        let local = try await generateLocally(
            text: text,
            store: store,
            generator: localGenerator,
            rich: contextStore.buildRichContext(from: store),
            agent: agent
        )
        return (lostSignal && !isInsight) ? withOfflinePlan(local, store: store, reason: .noSignal) : local
    }

    // MARK: - Offline mode

    /// Proposal → confirm → plan, ending a stretch early, or nil for an
    /// ordinary turn. Never runs before the safety check.
    private func offlineIntentResponse(for text: String) async -> AriaResponse? {
        let today = AriaOfflineDay.string(Date())
        let offline = AriaOfflineStore.shared
        let state = offline.update { $0.closeWindowIfOver(today: today) }

        if let proposal = state.pendingProposal {
            if AriaOfflineIntent.isConfirmation(text) {
                offline.update {
                    $0.pendingProposal = nil
                    $0.window = proposal
                    $0.pack = nil
                }
                let planned = await fetchOfflinePack(for: proposal)
                AriaOperatingMode.refresh()
                return Self.offlineReply(AriaOfflineCopy.confirmed(proposal, planned: planned))
            }
            if AriaOfflineIntent.isDecline(text) {
                offline.update { $0.pendingProposal = nil }
                return Self.offlineReply(AriaOfflineCopy.declined)
            }
            // They moved on without answering: drop the proposal, answer normally.
            offline.update { $0.pendingProposal = nil }
        }

        if state.window != nil, AriaOfflineIntent.isEndingEarly(text) {
            offline.update { $0.closeWindow() }
            AriaOperatingMode.refresh()
            Task { await self.sendOfflineRecapIfDue() }
            return Self.offlineReply(AriaOfflineCopy.endedEarly)
        }

        // ARIA asked "will you be off the grid?" last turn.
        if let trip = state.pendingTrip {
            switch AriaTripAnswer.classify(text, trip: trip, today: today) {
            case .days(let window), .wholeTrip(let window):
                offline.update { $0.pendingTrip = nil }
                return propose(window, today: today)
            case .askWhichDays:
                // Keep the trip open; the next message should carry the days.
                return Self.offlineReply(AriaOfflineCopy.whichDays)
            case .noSignalNeeded:
                offline.update { $0.pendingTrip = nil }
                return Self.offlineReply(AriaOfflineCopy.tripStaysOnline)
            case .unrelated:
                offline.update { $0.pendingTrip = nil }
            }
        }

        // Says offline outright ("run locally Jan 7 to 10"): propose now.
        if let window = AriaOfflineIntent.parse(text, today: today) {
            return propose(window, today: today)
        }

        // Mentions a trip without saying whether there'll be signal: ask.
        if let trip = AriaOfflineIntent.trip(text, today: today) {
            offline.update { $0.pendingTrip = trip }
            let actions = trip.window == nil ? ["No, I'll have signal"] : ["Yes, the whole trip", "Some days", "No"]
            return Self.offlineReply(AriaOfflineCopy.tripQuestion(trip), actions: actions)
        }
        return nil
    }

    private func propose(_ window: AriaOfflineWindow, today: String) -> AriaResponse {
        if let problem = window.validationError(today: today) {
            return Self.offlineReply(problem)
        }
        AriaOfflineStore.shared.update { $0.pendingProposal = window }
        return Self.offlineReply(AriaOfflineCopy.proposal(window), actions: ["Yes", "No"])
    }

    /// The days Python planned for the window. False when the cloud can't be
    /// reached; the window still holds and ARIA says so.
    @discardableResult
    func fetchOfflinePack(for window: AriaOfflineWindow) async -> Bool {
        let config = ForgeAuthClient.shared.config
        guard config.awsLiveEnabled, !config.apiIsLoopback, AriaConnectivity.shared.isOnline else { return false }
        var request = URLRequest(url: baseURL.appendingPathComponent("ai/offline-pack"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try JSONEncoder().encode(AriaOfflinePackRequest(window))
            let (data, _) = try await ForgeAPI.send(request)
            let pack = try AriaOfflinePack.decode(data)
            guard pack.covers(window) else { return false }
            AriaOfflineStore.shared.update { state in
                if state.window == window { state.pack = pack }
            }
            return true
        } catch {
            return false
        }
    }

    /// After a stretch offline, tell the cloud which rule ran each day (rule
    /// ids only) so Claude and Grok pick up where the phone left off.
    func sendOfflineRecapIfDue() async {
        let state = AriaOfflineStore.shared.state
        guard let window = state.recapDue else { return }
        let config = ForgeAuthClient.shared.config
        guard config.awsLiveEnabled, !config.apiIsLoopback, AriaConnectivity.shared.isOnline else { return }
        var request = URLRequest(url: baseURL.appendingPathComponent("ai/offline-recap"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try JSONEncoder().encode(AriaOfflineRecapRequest(
                window: window,
                followed: state.followedInOrder(for: window),
                localTurns: state.localTurns
            ))
            _ = try await ForgeAPI.send(request)
            AriaOfflineStore.shared.update { $0.recapSent() }
        } catch {
            // Kept for the next cloud turn.
        }
    }

    /// Leads an on-device reply with why it's on-device, and on a planned
    /// day, with the step Python chose for this morning's readings. The
    /// readings stay on this phone.
    private func withOfflinePlan(_ reply: AriaResponse, store: AppStore, reason: AriaOnDeviceReason?) -> AriaResponse {
        let today = AriaOfflineDay.string(Date())
        let decision = AriaOperatingMode.runDecision(config: ForgeAuthClient.shared.config)
        let why: AriaOnDeviceReason? = reason ?? {
            if case .onDevice(let r) = decision { return r }
            return nil
        }()
        var lines: [String] = []
        if let why, let notice = AriaOfflineCopy.notice(why) { lines.append(notice) }

        let state = AriaOfflineStore.shared.update { $0.closeWindowIfOver(today: today) }
        if let window = state.window, window.contains(today) {
            if let day = state.pack?.day(today) {
                let readings = AriaOfflineReadings(
                    sleepHours: SleepData.lastNight(in: store.health.sleepData)?.totalHours,
                    readinessScore: store.health.readiness.hasScore ? Double(store.health.readiness.overall) : nil
                )
                if let rule = AriaOfflinePackEvaluator.pickRule(day, readings: readings) {
                    lines.append(AriaOfflineCopy.todayLine(rule))
                    AriaOfflineStore.shared.update { $0.followed[today] = rule.id }
                }
            }
            AriaOfflineStore.shared.update { $0.localTurns += 1 }
        }
        guard !lines.isEmpty else { return reply }
        var response = reply
        let lead = lines.joined(separator: " ")
        response.message = reply.message.isEmpty ? lead : lead + "\n\n" + reply.message
        if let prose = reply.proseSummary, !prose.isEmpty {
            response.proseSummary = lead + " " + prose
        }
        return response
    }

    private static func offlineReply(_ text: String, actions: [String]? = nil) -> AriaResponse {
        AriaResponse(
            responseType: "clarification",
            confidenceReason: "Offline mode — decided on this iPhone.",
            proseSummary: text,
            message: text,
            suggestedActions: actions,
            confidence: 1.0
        )
    }

    /// Lead a coaching reply with its care line ("Sharp is the kind I take
    /// seriously…"), whichever path wrote it. `/ai/chat` already leads with the
    /// same line, and on-device voice may have appended it, so it is never
    /// added twice. Live's thin-reply swap to a plan narrative would otherwise
    /// drop it.
    static func withCareLine(_ reply: AriaResponse, for text: String) -> AriaResponse {
        guard let line = AriaGuidancePolicy.careLine(text: text) else { return reply }
        var response = reply
        let message = reply.message.trimmingCharacters(in: .whitespacesAndNewlines)
        let prose = (reply.proseSummary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !message.contains(line) {
            let joiner = message == prose ? " " : "\n\n"
            response.message = message.isEmpty ? line : line + joiner + message
        }
        if !prose.isEmpty, !prose.contains(line) {
            response.proseSummary = line + " " + prose
        }
        return response
    }

    /// The chat reply for a safety decision. Same copy `/ai/chat` returns.
    static func safetyResponse(_ decision: AriaSafetyDecision) -> AriaResponse {
        var response = AriaResponse(
            responseType: "clarification",
            confidenceReason: "Safety policy — decided on this iPhone, same copy as the backend.",
            proseSummary: decision.prose,
            message: decision.prose,
            suggestedActions: decision.suggestedActions,
            confidence: 1.0
        )
        response.guidanceBand = decision.band
        response.safety = decision.safety
        return response
    }

    func fetchProactiveMessage(store: AppStore) async -> String? {
        contextStore.refreshProactiveInsight(from: store)
        return contextStore.lastProactiveInsight.map { AriaSoulStore.shared.speak($0) }
    }

    private func postChat(_ payload: AriaChatRequest) async throws -> AriaResponse {
        let url = baseURL.appendingPathComponent("ai/chat")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        // The Lambda gives up at 15 s. Past 20 s with no answer the signal is
        // the problem, so the phone answers instead of the default 60 s wait.
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)

        // ForgeAPI attaches the token, refreshes a single 401, and throws a
        // typed failure on anything non-2xx instead of returning it.
        let (data, _) = try await ForgeAPI.send(request)
        return try JSONDecoder().decode(AriaResponse.self, from: data)
    }

    private func generateLocally(
        text: String,
        store: AppStore,
        generator: TrainerResponseGenerator,
        rich: AriaRichContext,
        agent: AriaCoachAgent = .aria
    ) async throws -> AriaResponse {
        var trainerContext = store.makeTrainerContext(query: text)
        let occurrence = AriaReplyVariety.beginTurn(prompt: text)
        trainerContext.totalMessageCount = max(trainerContext.totalMessageCount, occurrence)

        // Prefer the dynamic plan engine for any training / theme request so
        // Solo Leveling (and siblings) always get a real themed session.
        let local: TrainerResponse
        let lower = text.lowercased()
        let isCycle = AriaCycleTools.shouldHandle(text)
        let isEmotional = AriaEmotionalSupportCoach.isEmotionalSupportQuery(text, context: trainerContext)
        let isArchetype = AriaArchetypeIntent.parse(text) != nil
        if isArchetype {
            local = try await RuleBasedResponseGenerator().generateResponse(for: text, context: trainerContext)
        } else if isEmotional, !AriaThemeResolver.isPlanRequest(text) || lower.contains("feel") || lower.contains("fight") {
            local = try await RuleBasedResponseGenerator().generateResponse(for: text, context: trainerContext)
        } else if AriaThemeResolver.isPlanRequest(text) {
            let plan = AriaPlanEngine.evaluate(input: text, context: trainerContext)
            if plan.shouldPersistTheme {
                store.setTrainingTheme(plan.theme, source: "plan_engine")
            }
            store.workout.todayWorkout = plan.workoutPlan
            local = TrainerResponse(
                content: plan.narrative,
                richCard: plan.richCard,
                suggestedActions: plan.suggestedActions,
                confidence: 0.93
            )
        } else if isCycle {
            // Force rule-based cycle path for accuracy when user asks about menstruation.
            local = try await RuleBasedResponseGenerator().generateResponse(for: text, context: trainerContext)
        } else {
            local = try await generator.generateResponse(for: text, context: trainerContext)
        }

        let memory = contextStore.memoryReference(for: text)

        var message = AriaReplyVariety.distinct(prompt: text, draft: local.content)
        if isCycle, let toolNote = AriaCycleTools.run(text: text) {
            message += "\n\n" + toolNote
        }
        if let memory, local.confidence >= 0.85 {
            message = "\(memory)\n\n\(message)"
        }

        return AriaResponse(
            message: message,
            richCard: local.richCard.flatMap(Self.payload(from:)),
            suggestedActions: local.suggestedActions,
            contextUpdates: ["relationship_level": min(10, rich.relationshipLevel + 1)],
            confidence: local.confidence,
            memoryReference: memory
        )
    }

    static func payload(from card: RichCardData) -> RichCardPayload? {
        switch card.type {
        case .workoutPlan:
            return CloudRichCard(
                type: "workout_plan",
                title: card.workoutName,
                workoutName: card.workoutName,
                durationMinutes: card.workoutDuration,
                exercises: (card.workoutExercises ?? []).map {
                    CloudRichCardExercise(name: $0.name, sets: $0.sets, reps: $0.reps)
                }
            )
        case .dataChart:
            return CloudRichCard(
                type: "data_chart",
                title: card.chartTitle,
                values: card.chartValues,
                insight: card.chartInsight
            )
        }
    }
}

enum AriaServiceError: Error {
    case badResponse
}

// MARK: - Onboarding guide (interview → first session)

/// Local scripts for ARIA-led onboarding handoff into live chat.
enum AriaOnboardingGuide {

    /// First hook on the welcome carousel — Meet beat, friend-first.
    static let welcomeTitle = "Hey — I'm ARIA."
    static let welcomeSpokenLine = "Hi — I'm ARIA. I'm really glad you're here. I'll take care of you like a friend who notices your sleep and your day."

    static func firstSessionScript(profile: OnboardingProfile, healthConnected: Bool) -> String {
        let name = profile.trimmedName.isEmpty ? "" : profile.firstName
        let hi = name.isEmpty ? "Hey" : "Hey \(name)"
        let healthLine = healthConnected
            ? " I’ll learn your sleep and movement with you — not to judge."
            : " Connect Apple Health anytime and I’ll learn with you — not to judge."
        switch profile.coachingStyle {
        case .driven:
            return "\(hi) — I'm ARIA. I'm here as an honest peer.\(healthLine) Ask me about last night, how you feel, or what you want today."
        case .balanced:
            return "\(hi) — I'm ARIA. I'll check in.\(healthLine) Ask me about last night, how you feel, or what you want today."
        case .supportive:
            return "\(hi) — I'm ARIA. I'll give you space and still be here.\(healthLine) Ask me about last night, how you feel, or what you want today."
        case .scientist:
            return "\(hi) — I'm ARIA. I'll notice patterns with you.\(healthLine) Ask me about last night, how you feel, or what you want today."
        case .elite:
            return "\(hi) — I'm ARIA. I'm here as an honest peer.\(healthLine) Ask me about last night, how you feel, or what you want today."
        }
    }

    static func mood(for style: OnboardingCoachingStyle) -> ARIAMood {
        switch style {
        case .driven, .elite: return .energized
        case .supportive: return .pushed
        case .scientist: return .focused
        case .balanced: return .calm
        }
    }

    static func welcomeChatMessage(profile: OnboardingProfile, healthConnected: Bool) -> String {
        var message = firstSessionScript(profile: profile, healthConnected: healthConnected)
        message += "\n\nI'm here. That's the first chat — tell me what’s going on and I’ll take care of you."
        if profile.guidanceOnlyMode {
            message += "\n\nFor anything you flagged, I only give lifestyle guidance — not diagnosis or treatment."
        }
        return message
    }
}

// MARK: - Data permissions

/// User-controlled, per-domain grants for what ARIA may use. Persisted locally
/// and sent with each request; the server redacts denied domains before
/// reasoning. Default is allow-all so nothing changes until the user opts out.
final class DataPermissionsStore: ObservableObject {
    static let shared = DataPermissionsStore()

    static let domains: [String] = [
        "sleep", "readiness", "activity", "training", "chronotype",
        "body", "nutrition", "profile", "progress", "lifestyle",
        "aging", "clinical_data",
    ]

    @Published private(set) var grants: [String: Bool]

    private let defaults = UserDefaults.standard
    private let storageKey = "forge.aria.dataPermissions"

    private init() {
        if let saved = UserDefaults.standard.dictionary(forKey: storageKey) as? [String: Bool] {
            var merged = saved
            for domain in Self.domains where merged[domain] == nil { merged[domain] = true }
            grants = merged
        } else {
            grants = Dictionary(Self.domains.map { ($0, true) }, uniquingKeysWith: { first, _ in first })
        }
    }

    func isAllowed(_ domain: String) -> Bool { grants[domain] ?? true }

    func setAllowed(_ allowed: Bool, for domain: String) {
        grants[domain] = allowed
        defaults.set(grants, forKey: storageKey)
    }

    var restrictedDomains: [String] { Self.domains.filter { grants[$0] == false } }

    func payloadIfRestricted() -> [String: Bool]? {
        restrictedDomains.isEmpty ? nil : grants
    }
}

// MARK: - Body model ingestion (/ai/observe)

extension AriaService {
    func observationSamples(from store: AppStore) -> [HealthSample] {
        let now = ISO8601DateFormatter().string(from: Date())
        let metrics = store.health.dailyMetrics
        var samples: [HealthSample] = [
            HealthSample(type: "hrv", value: Double(metrics.hrv), unit: "ms", timestamp: now, source: "apple-health"),
            HealthSample(type: "resting-heart-rate", value: Double(metrics.restingHR), unit: "bpm", timestamp: now, source: "apple-health"),
            HealthSample(type: "steps", value: Double(metrics.steps), unit: "count", timestamp: now, source: "apple-health"),
            HealthSample(type: "active-calories", value: Double(metrics.activeCalories), unit: "kcal", timestamp: now, source: "apple-health"),
        ]
        if let sleep = store.health.sleepData.first {
            samples.append(HealthSample(type: "sleep-stage", value: Double(sleep.deepMinutes), unit: "min", timestamp: sleep.date, source: "apple-health", stage: "deep"))
            samples.append(HealthSample(type: "sleep-stage", value: Double(sleep.remMinutes), unit: "min", timestamp: sleep.date, source: "apple-health", stage: "rem"))
            samples.append(HealthSample(type: "sleep-stage", value: Double(sleep.lightMinutes), unit: "min", timestamp: sleep.date, source: "apple-health", stage: "light"))
            samples.append(HealthSample(type: "sleep", value: sleep.totalHours * 60, unit: "min", timestamp: sleep.date, source: "apple-health"))
        }
        if let age = store.profile.userProfile.age {
            samples.append(HealthSample(type: "chronological-age", value: Double(age), unit: "years", timestamp: now, source: "apple-health"))
        }
        if let vo2 = HealthKitManager.shared.todayStats?.vo2Max, vo2 > 0 {
            samples.append(HealthSample(type: "vo2-max", value: vo2, unit: "ml/kg/min", timestamp: now, source: "apple-health"))
        }
        for vendor in AgingVendorStore.ages {
            samples.append(HealthSample(
                type: vendor.kind.rawValue.replacingOccurrences(of: "_", with: "-") + "-age",
                value: vendor.years,
                unit: "years",
                timestamp: now,
                source: vendor.source
            ))
        }
        return samples
    }

    func observe(store: AppStore, message: String? = nil) async throws -> ObserveResponse {
        // Wearable / Apple Health samples stay on this iPhone. ARIA reads them
        // locally and gives an opinion. Forge is not a health warehouse.
        _ = message
        _ = await BiometricsObserveService.shared.observe(store: store)
        let samples = observationSamples(from: store)
        for sample in samples {
            AgingVendorStore.ingest(
                metricType: sample.type,
                years: sample.value,
                source: sample.source ?? "apple-health"
            )
        }
        let aging = AgingBridge.snapshot(
            age: store.profile.userProfile.age,
            sexFemale: store.profile.userProfile.biologicalSex == .female ? true
                : store.profile.userProfile.biologicalSex == .male ? false : nil,
            stats: HealthKitManager.shared.todayStats
        )
        var derived: [String: BiometricEstimate] = [
            "hrv": BiometricEstimate(
                name: "hrv",
                value: Double(store.health.dailyMetrics.hrv),
                state: store.health.dailyMetrics.hrv >= 50 ? "ok" : "low",
                confidence: 0.8,
                method: "local-day",
                detail: "Today's HRV on this phone"
            ),
            "steps": BiometricEstimate(
                name: "steps",
                value: Double(store.health.dailyMetrics.steps),
                state: "ok",
                confidence: 0.8,
                method: "local-day",
                detail: "Today's steps"
            )
        ]
        if let bio = aging.biologicalAge {
            derived["biological_age"] = BiometricEstimate(
                name: "biological_age",
                value: bio,
                state: aging.state.rawValue,
                confidence: aging.confidence,
                method: "fusion:aging",
                detail: aging.oneBreathLine.isEmpty ? aging.comparisonLine : aging.oneBreathLine
            )
        }
        if let fitness = aging.fitnessAge {
            derived["fitness_age"] = BiometricEstimate(
                name: "fitness_age",
                value: fitness,
                state: aging.state.rawValue,
                confidence: aging.confidence,
                method: "vo2",
                detail: aging.oneBreathLine.isEmpty ? "Fitness age from VO₂" : aging.oneBreathLine
            )
        }
        return ObserveResponse(
            classification: ClassificationSummary(accepted: samples.count, rejected: 0),
            snapshot: BodySnapshot(
                confidence: max(store.health.readiness.overall > 0 ? 0.82 : 0.4, aging.confidence),
                observationCount: samples.count,
                sources: Array(Set(["apple-health"] + aging.sources.map { $0.split(separator: ":").first.map(String.init) ?? $0 })),
                systems: [
                    "recovery": SystemStateDTO(
                        system: "recovery",
                        status: store.health.readiness.overall >= 70 ? "ready" : "protect",
                        summary: "Readiness \(store.health.readiness.overall)",
                        confidence: 0.8
                    )
                ],
                derived: derived,
                anomalies: []
            ),
            restrictedDomains: DataPermissionsStore.shared.restrictedDomains.isEmpty
                ? nil
                : DataPermissionsStore.shared.restrictedDomains,
            ariaResponse: nil
        )
    }
}

// MARK: - Cycle Health predictive modeling (/cycle/predict)

extension AriaService {
    /// Stateless calibrated Cycle Health forecast via `POST /cycle/predict`.
    /// Returns `nil` when offline, unauthenticated, in dummy/local-testing mode,
    /// or if the backend cannot be reached so `MenstrualHealthStore` falls back
    /// cleanly to its deterministic on-device forecast.
    func predictCycleRhythm(_ payload: CyclePredictRequest) async -> CyclePredictiveForecast? {
        let config = ForgeAuthClient.shared.config
        guard config.awsLiveEnabled,
              !config.apiIsLoopback,
              AriaConnectivity.shared.isOnline,
              ForgeAuthClient.shared.session != nil,
              !Self.shouldUseTestReadyDummy,
              !AriaOperatingMode.current.isLocalTesting else {
            return nil
        }

        var request = URLRequest(url: baseURL.appendingPathComponent("cycle/predict"))
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try JSONEncoder().encode(payload)
            let (data, _) = try await ForgeAPI.send(request)
            return try JSONDecoder().decode(CyclePredictiveForecast.self, from: data)
        } catch {
            return nil
        }
    }
}

// MARK: - Unified Predictive Learning Orchestrator (/intelligence/orchestrate)

struct PredictiveOrchestrationRequest: Codable, Sendable {
    struct SleepNightInput: Codable, Sendable {
        let start: String
        let end: String
        let asleepHours: Double
    }

    struct CycleInput: Codable, Sendable {
        let cycleLengths: [Int]
        let bleedDurations: [Int]
        let dayInCycle: Int?
        let lastPeriodStart: String?
        let asOfDate: String?
        let isBleeding: Bool?
        let hormonalContraception: Bool
    }

    struct LearnerInput: Codable, Sendable {
        let tdAlpha: Double
        let calibration: Double
    }

    struct CharacterProfileInput: Codable, Sendable {
        let stance: String?
        let experience: String?
        let peopleEnergy: String?
        let preferredSurfaces: [String]?
        let quietMode: Bool?
    }

    let sources: [String]
    let sourceStatus: [String: String]?
    let neuralEnabled: Bool?
    let shadowMode: Bool?
    let privacyLocalOnly: Bool?
    let currentReadiness: Int
    let sleepMinutes: Int
    let sleepNeedMinutes: Int
    let hrvMs: Int
    let hrvBaselineMs: Int?
    let restingHr: Int
    let restingHrBaseline: Int?
    let todayStrain: Double
    let plannedStrain: Double
    let acwr: Double?
    let stressLevel: Int?
    let isLutealPhase: Bool?
    let sleepNights: [SleepNightInput]
    let cycle: CycleInput?
    let learner: LearnerInput?
    let characterProfile: CharacterProfileInput?
}

struct PredictiveOrchestrationResponse: Codable, Sendable, Equatable {
    struct NeuralGatePayload: Codable, Sendable, Equatable {
        let active: Bool
        let reason: String
        let sourcesCount: Int
    }

    struct NeuralPredictionPayload: Codable, Sendable, Equatable {
        let architecture: String
        let recoveryIndex: Double
        let strainCapacity: Double
        let sleepUrgency: Double
    }

    struct LogicalInferencePayload: Codable, Sendable, Equatable {
        let rulesFired: [String]
        let guardrailActive: Bool
        let logicalPosture: String
    }

    struct LearnerStatePayload: Codable, Sendable, Equatable {
        let tdAlpha: Double
        let calibration: Double
        let temperature: Double
        let verdict: String
    }

    struct CircadianPayload: Codable, Sendable, Equatable {
        let nightsAnalyzed: Int
        let sleepNeedHours: Double
        let sleepDebtHours: Double
        let currentEnergy: Double
        let currentWindow: String
        let melatoninOnsetHour: Double
    }

    struct ReadinessForecastPayload: Codable, Sendable, Equatable {
        let predictedScore: Int
        let confidence: String
        let posture: String
    }

    struct ShadowMetricsPayload: Codable, Sendable, Equatable {
        let confidenceDelta: Double?
        let predictedScoreDelta: Int?
        let postureAgreement: Bool?
        let actionAgreement: Bool?
        let guardrailAlignment: Bool?
    }

    struct ShadowComparisonPayload: Codable, Sendable, Equatable {
        let mode: String
        let schemaVersion: String?
        let agreement: Bool
        let promoted: Bool
        let promotionDecision: String
        let divergenceReasons: [String]
        let metrics: ShadowMetricsPayload?
        let neuralContribution: String?
    }

    struct HomeDirectivePayload: Codable, Sendable, Equatable {
        let headline: String?
        let posture: String?
        let predictedScore: Int?
        let priorityAction: String?
        let guardrail: String?
    }

    struct TrainDirectivePayload: Codable, Sendable, Equatable {
        let sessionType: String?
        let targetZone: Int?
        let intensityCap: String?
        let directive: String?
        let guardrail: String?
    }

    struct SleepDirectivePayload: Codable, Sendable, Equatable {
        let action: String?
        let directive: String?
        let guardrail: String?
    }

    struct ChatDirectivePayload: Codable, Sendable, Equatable {
        let posture: String?
        let focus: String?
        let stance: String?
        let guardrailActive: Bool?
        let privacySafe: Bool?
    }

    struct SurfaceDirectivesPayload: Codable, Sendable, Equatable {
        let home: HomeDirectivePayload?
        let train: TrainDirectivePayload?
        let sleep: SleepDirectivePayload?
        let chat: ChatDirectivePayload?
    }

    struct ProactiveTaskPayload: Codable, Sendable, Equatable {
        let id: String
        let kind: String
        let surface: String
        let agent: String
        let priority: Int
        let action: String?
        let guardrail: String?
        let reason: String?
    }

    struct AgenticHarnessPayload: Codable, Sendable, Equatable {
        let directives: SurfaceDirectivesPayload?
        let proactiveTasks: [ProactiveTaskPayload]?
    }

    let schemaVersion: String
    let orchestratorVersion: String?
    let neuralWeightVersion: String?
    let executionMode: String?
    let modelsActive: [String]
    let overallConfidence: Double
    let unifiedHeadline: String
    let prioritizedAction: String
    let neuralGate: NeuralGatePayload?
    let neuralPrediction: NeuralPredictionPayload?
    let logicalInference: LogicalInferencePayload?
    let circadian: CircadianPayload?
    let learnerState: LearnerStatePayload
    let readinessForecast: ReadinessForecastPayload?
    let shadowComparison: ShadowComparisonPayload?
    let agenticHarness: AgenticHarnessPayload?

    var homePriorityAction: String {
        if let home = agenticHarness?.directives?.home?.priorityAction, !home.isEmpty {
            return home
        }
        if let homeTask = agenticHarness?.proactiveTasks?.first(where: { $0.surface == "home" })?.action,
           !homeTask.isEmpty {
            return homeTask
        }
        return prioritizedAction
    }

    /// Client-side promotion safety: keep PredictiveCoach authoritative unless
    /// the orchestrated forecast stays inside the same score/posture band.
    func agreesWithPredictiveCoach(
        predictedScore: Int,
        posture: String,
        maxScoreDelta: Int = 3
    ) -> Bool {
        guard let forecast = readinessForecast else { return true }
        if forecast.posture != posture { return false }
        return abs(forecast.predictedScore - predictedScore) <= maxScoreDelta
    }
}

extension AriaService {
    /// Calls `POST /intelligence/orchestrate` to fuse Readiness Forecast,
    /// Tomorrow Budgets, Circadian Rhythm, Wind-Down, Cycle, Workout Suggestion,
    /// and ARIA Self-Trainer calibration. Returns `nil` when offline/dummy so
    /// on-device `PredictiveCoach` stays authoritative.
    func orchestratePredictions(_ payload: PredictiveOrchestrationRequest) async -> PredictiveOrchestrationResponse? {
        let config = ForgeAuthClient.shared.config
        guard config.awsLiveEnabled,
              !config.apiIsLoopback,
              AriaConnectivity.shared.isOnline,
              ForgeAuthClient.shared.session != nil,
              !Self.shouldUseTestReadyDummy,
              !AriaOperatingMode.current.isLocalTesting else {
            return nil
        }

        var request = URLRequest(url: baseURL.appendingPathComponent("intelligence/orchestrate"))
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try JSONEncoder().encode(payload)
            let (data, _) = try await ForgeAPI.send(request)
            return try JSONDecoder().decode(PredictiveOrchestrationResponse.self, from: data)
        } catch {
            return nil
        }
    }
}

// MARK: - Reliability

extension AriaService {

    /// Whether local testing is answering with Apple's on-device model or the
    /// rule engine. Same check, same Simulator guard, as
    /// `LocalTestingOrchestrator`'s own choice of generator.
    static var onDeviceModelIsAvailable: Bool {
        #if canImport(FoundationModels) && !targetEnvironment(simulator)
        return FoundationModelsResponseGenerator().isAvailable
        #else
        return false
        #endif
    }
}

/// One ARIA turn's route and outcome, filled in as `AriaService` routes it and
/// recorded once when the turn ends. Holds no text.
@MainActor
final class AriaTurnTrace {
    let surface: AriaReliabilitySurface
    let startedAt = ContinuousClock.now
    var route: AriaReliabilityRoute = .unknown
    /// Set when the cloud failed and an on-device reply stood in.
    var fallback: ReliabilityError?
    private var finished = false

    init(surface: AriaReliabilitySurface) {
        self.surface = surface
    }

    func finish(throwing error: Error? = nil) {
        guard !finished else { return }
        finished = true
        let latency = ReliabilityLog.elapsedMs(since: startedAt)
        if let error {
            let classified = AriaReliabilityClassifier.classifyApp(error)
            if classified.kind == .cancelled {
                ReliabilityLog.recordAria(route: route, surface: surface, outcome: .cancelled, latencyMs: latency, error: classified)
                return
            }
            // A cloud failure whose fallback also failed: the cloud is the cause.
            ReliabilityLog.recordAria(route: route, surface: surface, outcome: .failure, latencyMs: latency, error: fallback ?? classified)
            ForgePerf.event("ariaFailure", category: .aria)
        } else if let fallback {
            ReliabilityLog.recordAria(route: route, surface: surface, outcome: .fallback, latencyMs: latency, error: fallback)
            ForgePerf.event("ariaFallback", category: .aria)
        } else {
            ReliabilityLog.recordAria(route: route, surface: surface, outcome: .success, latencyMs: latency)
        }
    }
}

/// App-side `ForgeAPI.Failure` and on-device model errors reduced through
/// ForgeCore's classifier. The HTTP body is discarded (`_`) so a server
/// echo of a message or a health value cannot reach the ledger.
extension AriaReliabilityClassifier {

    static func classifyApp(_ error: Error) -> ReliabilityError {
        if let failure = error as? ForgeAPI.Failure {
            return classify(failure)
        }
        #if canImport(FoundationModels)
        if let generation = error as? LanguageModelSession.GenerationError {
            return classify(generation)
        }
        #endif
        return classify(error)
    }

    static func classify(_ failure: ForgeAPI.Failure) -> ReliabilityError {
        switch failure {
        case .http(let status, _):
            return classifyHTTP(status: status, isAriaPaused: failure.isAriaPaused)
        case .transport(let error):
            return classifyTransport(error)
        case .auth:
            return classifyAuth()
        case .notConfigured:
            return classifyNotConfigured()
        }
    }

    #if canImport(FoundationModels)
    static func classify(_ error: LanguageModelSession.GenerationError) -> ReliabilityError {
        switch error {
        case .guardrailViolation:
            return ReliabilityError(kind: .onDeviceGuardrail, domain: "foundation_models")
        case .exceededContextWindowSize:
            return ReliabilityError(kind: .onDeviceContextWindow, domain: "foundation_models")
        case .assetsUnavailable:
            return ReliabilityError(kind: .onDeviceModelUnavailable, domain: "foundation_models")
        case .rateLimited:
            return ReliabilityError(kind: .rateLimited, domain: "foundation_models")
        default:
            return ReliabilityError(kind: .onDeviceModel, domain: "foundation_models")
        }
    }
    #endif
}
