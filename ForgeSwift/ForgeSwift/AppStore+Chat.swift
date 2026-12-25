import Foundation
import Combine
import UIKit
import ForgeCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Serial queue for chat persistence (see `AppStore.persistChatSession`).
/// File-scope so the main-actor `AppStore` can hand work to it.
private let chatPersistQueue = DispatchQueue(label: "com.forge.chat-persist", qos: .utility)

extension AppStore {

    /// Enough transcript for real continuity, small enough to stay cheap to
    /// store and to summarize into the prompt context.
    private static let maxPersistedMessages = 80

    private static let xpPerChatLevel = 100

    /// Verbatim turns that ride with every remote/local prompt.
    private static let recentTurnWindow = 10

    /// Cap for durable memory anchors persisted independently of the transcript.
    private static let maxDurableAnchors = 12

    var chatXPProgress: Double { Double(chat.chatXP % Self.xpPerChatLevel) / Double(Self.xpPerChatLevel) }

    var chatXPToNextLevel: Int { Self.xpPerChatLevel - (chat.chatXP % Self.xpPerChatLevel) }

    private struct ChatSessionDocument: Codable {
        var version: Int
        var messages: [ChatMessage]
        var xp: Int
        var level: Int
        var durableAnchors: [String]
        var updatedAt: Date
    }

    /// Awards XP and returns `true` when the award crossed a level boundary,
    /// so the caller can fire the celebration without owning the numbers.
    @discardableResult
    func awardChatXP(_ amount: Int) -> Bool {
        guard amount > 0 else { return false }
        chat.chatXP += amount
        let newLevel = (chat.chatXP / Self.xpPerChatLevel) + 1
        guard newLevel > chat.chatLevel else {
            persistChatSession()
            return false
        }
        chat.chatLevel = newLevel
        persistChatSession()
        return true
    }

    /// Records a standing fact ARIA should remember across sessions (goal, injury, preference).
    func rememberDurable(_ anchor: String) {
        let trimmed = anchor.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        chat.durableMemoryAnchors.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        chat.durableMemoryAnchors.insert(trimmed, at: 0)
        if chat.durableMemoryAnchors.count > Self.maxDurableAnchors {
            chat.durableMemoryAnchors = Array(chat.durableMemoryAnchors.prefix(Self.maxDurableAnchors))
        }
        persistChatSession()
        AriaContextStore.shared.fileSpoken(trimmed)
    }

    /// Saves the transcript. The snapshot and the storage key are taken here,
    /// on the main actor; JSON encoding and the data writes run on
    /// `chatPersistQueue` so a send, reaction or stream end does not encode up
    /// to 80 messages on the main thread. Writes stay in call order.
    ///
    /// The key is captured now on purpose: sign-out and sign-in call this and
    /// then change the user id the key is derived from.
    func persistChatSession() {
        if chat.chatMessages.count > Self.maxPersistedMessages {
            chat.chatMessages = Array(chat.chatMessages.suffix(Self.maxPersistedMessages))
        }
        // A failed reply only exists to offer "Try again"; it isn't something
        // ARIA said, so it never reaches the saved transcript.
        let recent = Array(chat.chatMessages.suffix(Self.maxPersistedMessages))
            .filter { $0.retryPrompt == nil }
        let doc = ChatSessionDocument(
            version: 3,
            messages: recent,
            xp: chat.chatXP,
            level: max(1, chat.chatLevel),
            durableAnchors: chat.durableMemoryAnchors,
            updatedAt: Date()
        )
        let sessionKey = chatSessionStorageKey()
        let anchors = chat.durableMemoryAnchors
        let anchorsKey = Self.durableMemoryKey
        // Keep legacy XP keys warm for any older readers. These stay
        // synchronous: `chatXP` / `chatLevel` also write them in `didSet`, and
        // a queued write must never land after a newer value.
        UserDefaults.standard.set(chat.chatXP, forKey: Self.chatXPKey)
        UserDefaults.standard.set(chat.chatLevel, forKey: Self.chatLevelKey)
        chatPersistQueue.async {
            guard let data = try? JSONEncoder().encode(doc) else {
                ReliabilityLog.noteFailure(.persistence, .chatSessionSave, kind: .encoding)
                return
            }
            UserDefaults.standard.set(data, forKey: sessionKey)
            if let anchorData = try? JSONEncoder().encode(anchors) {
                UserDefaults.standard.set(anchorData, forKey: anchorsKey)
            }
        }
    }

    /// Blocks until queued chat writes have landed. Call before reading or
    /// deleting the stored transcript, and when the app leaves the foreground.
    func flushChatPersistence() {
        chatPersistQueue.sync {}
    }

    /// Back-compat alias used throughout the chat pipeline.
    private func persistChatHistory() { persistChatSession() }

    func restoreChatHistory() {
        // A save may still be queued; read what it wrote, not what it replaces.
        flushChatPersistence()
        // Preferred: scoped v3 session for the signed-in user.
        let scopedKey = chatSessionStorageKey()
        if let data = UserDefaults.standard.data(forKey: scopedKey) {
            if let doc = try? JSONDecoder().decode(ChatSessionDocument.self, from: data) {
                chat.chatMessages = doc.messages
                chat.chatXP = max(0, doc.xp)
                chat.chatLevel = max(1, doc.level, (chat.chatXP / Self.xpPerChatLevel) + 1)
                chat.durableMemoryAnchors = doc.durableAnchors
                return
            }
            // A saved chat that no longer decodes is lost history; count it
            // and quarantine the bytes before the next save overwrites them.
            DecodeQuarantine.quarantine(data, store: "chat-session")
            ReliabilityLog.noteFailure(.persistence, .chatSessionRestore, kind: .decoding)
        }

        // Migrate unscoped v3 (pre-multi-user) into the current user's key.
        if scopedKey != Self.chatSessionKey,
           let data = UserDefaults.standard.data(forKey: Self.chatSessionKey),
           let doc = try? JSONDecoder().decode(ChatSessionDocument.self, from: data) {
            chat.chatMessages = doc.messages
            chat.chatXP = max(0, doc.xp)
            chat.chatLevel = max(1, doc.level, (chat.chatXP / Self.xpPerChatLevel) + 1)
            chat.durableMemoryAnchors = doc.durableAnchors
            persistChatSession()
            return
        }

        // Preferred: single v3 session document.
        if let data = UserDefaults.standard.data(forKey: Self.chatSessionKey),
           let doc = try? JSONDecoder().decode(ChatSessionDocument.self, from: data) {
            chat.chatMessages = doc.messages
            chat.chatXP = max(0, doc.xp)
            // Level is always derived from XP so the two never drift.
            chat.chatLevel = max(1, doc.level, (chat.chatXP / Self.xpPerChatLevel) + 1)
            chat.durableMemoryAnchors = doc.durableAnchors
            return
        }

        // Migrate v2 transcript array + separate XP keys.
        if let data = UserDefaults.standard.data(forKey: Self.chatHistoryKeyLegacyV2)
            ?? UserDefaults.standard.data(forKey: Self.chatHistoryKeyLegacyV1),
           let saved = try? JSONDecoder().decode([ChatMessage].self, from: data),
           !saved.isEmpty {
            chat.chatMessages = saved
            chat.chatXP = max(0, UserDefaults.standard.integer(forKey: Self.chatXPKey))
            chat.chatLevel = max(1, UserDefaults.standard.integer(forKey: Self.chatLevelKey), (chat.chatXP / Self.xpPerChatLevel) + 1)
            if let anchorData = UserDefaults.standard.data(forKey: Self.durableMemoryKey),
               let anchors = try? JSONDecoder().decode([String].self, from: anchorData) {
                chat.durableMemoryAnchors = anchors
            }
            persistChatSession()
            UserDefaults.standard.removeObject(forKey: Self.chatHistoryKeyLegacyV2)
            UserDefaults.standard.removeObject(forKey: Self.chatHistoryKeyLegacyV1)
            return
        }

        // First launch, or a transcript we can no longer decode.
        // Opening line comes from seedAriaWelcomeFromOnboarding after the interview.
        chat.chatMessages = []
        chat.chatLevel = max(1, (chat.chatXP / Self.xpPerChatLevel) + 1)
        if let anchorData = UserDefaults.standard.data(forKey: Self.durableMemoryKey),
           let anchors = try? JSONDecoder().decode([String].self, from: anchorData) {
            chat.durableMemoryAnchors = anchors
        }
    }

    /// Wipes the transcript and momentum — used by sign-out / reset flows.
    func clearChatHistory() {
        // Let any queued save land first, or it would write the transcript
        // back after the removals below.
        flushChatPersistence()
        chat.chatMessages = []
        chat.chatXP = 0
        chat.chatLevel = 1
        chat.durableMemoryAnchors = []
        chat.streamingMessageId = nil
        chat.streamingVisibleCount = 0
        UserDefaults.standard.removeObject(forKey: chatSessionStorageKey())
        UserDefaults.standard.removeObject(forKey: Self.chatSessionKey)
        UserDefaults.standard.removeObject(forKey: Self.chatHistoryKeyLegacyV2)
        UserDefaults.standard.removeObject(forKey: Self.chatHistoryKeyLegacyV1)
        UserDefaults.standard.removeObject(forKey: Self.chatXPKey)
        UserDefaults.standard.removeObject(forKey: Self.chatLevelKey)
        UserDefaults.standard.removeObject(forKey: Self.durableMemoryKey)
    }

    /// Sign-out path: keep the user's transcript on disk, wipe the live store.
    func resetInMemoryChat() {
        chat.chatMessages = []
        chat.chatXP = 0
        chat.chatLevel = 1
        chat.durableMemoryAnchors = []
        chat.streamingMessageId = nil
        chat.streamingVisibleCount = 0
        chat.lastSuggestedActions = []
    }

    /// Pull `/chat/threads/current` and merge without clobbering a live local transcript.
    func syncChatHistoryFromCloud() async {
        guard ForgeCloudSync.shared.isRemoteEligible else { return }
        do {
            let thread = try await ForgeCloudSync.shared.fetchChatThread()
            mergeCloudThread(thread)
            health.lastCloudSyncError = nil
        } catch let failure as ForgeAPI.Failure {
            if !failure.deservesOfflineFallback {
                health.lastCloudSyncError = failure.userMessage
            }
        } catch {
            health.lastCloudSyncError = nil
        }
    }

    func mergeCloudThread(_ thread: CloudChatThread) {
        if thread.looksLikeDemoSeed { return }
        let mapped = thread.messages.compactMap { $0.toChatMessage() }
        guard !mapped.isEmpty else { return }
        if chat.chatMessages.isEmpty {
            chat.chatMessages = mapped
            persistChatSession()
            return
        }
        var byId = Dictionary(chat.chatMessages.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        var added = false
        for message in mapped where byId[message.id] == nil {
            byId[message.id] = message
            added = true
        }
        guard added else { return }
        chat.chatMessages = byId.values.sorted { $0.timestamp < $1.timestamp }
        persistChatSession()
    }
    /// when the backend returns a full message. Does not mutate stored content.
    func beginStreamingReveal(for messageId: String, fullLength: Int) {
        streamingRevealTask?.cancel()
        chat.streamingMessageId = messageId
        chat.streamingVisibleCount = min(24, fullLength)
        streamingRevealTask = Task { @MainActor in
            // 20 Hz. Every tick publishes on the store, which re-evaluates
            // every view observing it, so the old 18 ms (~55 Hz) loop cost
            // ~3x the work for no visible gain. The step grows by the same
            // factor (50/18), so a reveal still takes as long as before, and
            // the row's 0.05 s linear animation now matches the tick.
            let step = max(8, Int((Double(fullLength) * 50 / (40 * 18)).rounded(.up)))
            while !Task.isCancelled, chat.streamingMessageId == messageId, chat.streamingVisibleCount < fullLength {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard !Task.isCancelled else { return }
                chat.streamingVisibleCount = min(fullLength, chat.streamingVisibleCount + step)
            }
            if !Task.isCancelled, chat.streamingMessageId == messageId {
                chat.streamingMessageId = nil
                chat.streamingVisibleCount = 0
            }
        }
    }

    /// Everything the intent resolver may read about this turn.
    ///
    /// Affinity is derived from the transcript rather than held as separate
    /// state, so it works identically on the live path and in local testing and
    /// cannot drift out of sync with what was actually said.
    func intentSignals(for text: String) -> AriaIntentInput {
        let classifier = RuleBasedResponseGenerator()
        var affinity: [String: Int] = [:]
        for message in chat.chatMessages.suffix(40) where message.role == .user {
            let domain = classifier.domain(of: message.content)
            // The coach router's vocabulary and the resolver's overlap but are
            // not identical; only count the ones the resolver can act on.
            if AriaIntentDomain(rawValue: domain.rawValue) != nil {
                affinity[domain.rawValue, default: 0] += 1
            }
        }

        let lastNight = SleepData.lastNight(in: health.sleepData)
        // A run of short nights only counts when it reaches last night, and it
        // ends at the first missing calendar day between adjacent nights.
        var shortRun = 0
        if lastNight != nil {
            let calendar = Calendar.current
            var previousDay: Date?
            for night in health.sleepData.prefix(4) {
                guard night.totalHours < 6.5 else { break }
                let day = ForgeDates.parse(night.date).map { calendar.startOfDay(for: $0) }
                if let previousDay, let day,
                   calendar.dateComponents([.day], from: day, to: previousDay).day != 1 {
                    break
                }
                shortRun += 1
                previousDay = day
            }
        }
        let today = ISO8601DateFormatter()
        today.formatOptions = [.withFullDate]
        let todayKey = String(today.string(from: Date()).prefix(10))
        let living = AriaContextStore.shared.context
        var facts = chat.durableMemoryAnchors
        let ingestBlobs = living.lastInsights + living.recentPatterns + living.currentGoals + living.constraints
        for blob in ingestBlobs {
            if facts.contains(blob) { continue }
            facts.append(blob)
            if facts.count >= 24 { break }
        }
        let fromChat = 1 + chat.chatMessages.count / 3
        let fromBond = living.relationshipLevel
        var bond = fromChat
        if fromBond > bond { bond = fromBond }
        if bond < 1 { bond = 1 }
        if bond > 10 { bond = 10 }

        return AriaIntentInput(
            text: text,
            readiness: health.readiness.overall > 0 ? health.readiness.overall : nil,
            sleepMinutesLastNight: lastNight.map { SleepData.minutes(fromHours: $0.totalHours) },
            consecutiveShortNights: shortRun,
            hasSessionLoggedToday: health.workoutHistory.contains { $0.date.hasPrefix(todayKey) },
            cycleTrackingAvailable: AriaCoachAgentRouter.cycleAvailable(),
            topicAffinity: affinity,
            rememberedFacts: facts,
            calendarTags: living.lifestyleTags.filter { tag in
                tag.hasPrefix("calendar:")
            },
            relationshipLevel: bond
        )
    }

    func visibleContent(for message: ChatMessage) -> String {
        guard chat.streamingMessageId == message.id, chat.streamingVisibleCount > 0 else {
            return message.content
        }
        let content = message.content
        let end = min(chat.streamingVisibleCount, content.count)
        let idx = content.index(content.startIndex, offsetBy: end)
        if idx == content.endIndex { return content }

        // Reveal by word, not by character. The counter still advances in small
        // character steps — that is what keeps the ramp smooth and length-
        // independent — but the text shown is cut back to the last completed
        // word. Watching "recover" arrive as "reco", "recov", "recove" reads as
        // a rendering glitch; whole words arriving in sequence reads as
        // thinking.
        //
        // Source-agnostic on purpose: this is the same reveal whether the string
        // came from `LocalTestingOrchestrator`, the offline generator, or a real
        // streaming backend, so none of them needs its own presentation path.
        let shown = content[..<idx]
        if let lastBreak = shown.lastIndex(where: { $0 == " " || $0 == "\n" }) {
            return String(content[..<lastBreak])
        }
        // Still inside the very first word — show the partial rather than an
        // empty bubble, which would collapse the layout and then jump.
        return String(shown)
    }

    // MARK: - Onboarding Persistence

    /// Replaces mock chat with a personalized ARIA first message after onboarding.
    func seedAriaWelcomeFromOnboarding(message: String, suggestedActions: [String] = []) {
        let welcome = ChatMessage(
            id: "aria-onboarding-\(UUID().uuidString.prefix(8))",
            role: .trainer,
            content: message,
            timestamp: Date(),
            confidence: 0.92,
            suggestedActions: suggestedActions.isEmpty
                ? ["Show today's plan", "How does readiness work?", "Adjust my goals"]
                : suggestedActions
        )
        chat.chatMessages = [welcome]
        chat.lastSuggestedActions = welcome.suggestedActions ?? []
        persistChatHistory()
    }

    /// Intimacy CTA: the human's short opener plus ARIA's on-device opening.
    func seedIntimacyConversation(_ session: IntimacyChatSession) {
        if self.session.isInAriaFirstBond {
            completeAriaFirstBond()
        }
        let user = ChatMessage(
            id: UUID().uuidString,
            role: .user,
            content: session.userOpener,
            timestamp: Date()
        )
        let aria = ChatMessage(
            id: UUID().uuidString,
            role: .trainer,
            content: session.ariaOpening,
            timestamp: Date(),
            confidence: 0.94,
            suggestedActions: session.suggestedActions,
            coachAgent: AriaCoachAgent.aria.rawValue
        )
        chat.chatMessages.append(user)
        chat.chatMessages.append(aria)
        chat.lastSuggestedActions = session.suggestedActions
        chat.lastRoutedCoachAgent = .aria
        beginStreamingReveal(for: aria.id, fullLength: aria.content.count)
        persistChatHistory()
    }

    // MARK: - Workout Actions

    func addMessage(_ message: ChatMessage) {
        chat.chatMessages.append(message)
        persistChatHistory()
    }

    /// First time in this tab: a live yes/no conversation, not a tour.
    func startAriaFirstBondIfNeeded() {
        if ariaFirstBondForceReplay {
            ariaFirstBondForceReplay = false
            beginAriaFirstBond()
            return
        }
        if session.hasCompletedAriaUseOnboarding {
            session.isInAriaFirstBond = false
            return
        }
        let alreadyTalked = chat.chatMessages.contains { $0.role == .user && !AriaFirstBond.isBondMessageID($0.id) }
        if alreadyTalked {
            completeAriaUseOnboarding()
            return
        }
        if chat.chatMessages.contains(where: { $0.id == AriaFirstBond.openingID }) {
            session.isInAriaFirstBond = true
            return
        }
        beginAriaFirstBond()
    }

    private func bondContext() -> AriaFirstBond.Context {
        AriaFirstBond.Context(
            name: profile.userProfile.name,
            snapshot: AriaFirstHealthBriefing.snapshot(from: self),
            goal: profile.userProfile.fitnessGoals.first?.label,
            cycleAvailable: AriaCoachAgentRouter.cycleAvailable()
        )
    }

    private func beginAriaFirstBond() {
        let turn = AriaFirstBond.start(bondContext())
        ariaFirstBondBeat = turn.next
        session.isInAriaFirstBond = true
        let msg = ChatMessage(
            id: AriaFirstBond.openingID,
            role: .trainer,
            content: turn.message,
            timestamp: Date(),
            confidence: 0.94,
            suggestedActions: turn.replies,
            coachAgent: AriaCoachAgent.aria.rawValue
        )
        if chat.chatMessages.contains(where: { $0.role == .user }) {
            chat.chatMessages.append(msg)
        } else {
            chat.chatMessages = [msg]
        }
        chat.lastSuggestedActions = AriaFirstBond.repliesForDisplay(turn.replies)
        beginStreamingReveal(for: msg.id, fullLength: msg.content.count)
        persistChatHistory()
    }

    /// Ends the first-bond interview so a later CTA (intimacy, etc.) can
    /// open a real ARIA turn instead of staying trapped in onboarding beats.
    func completeAriaFirstBond() {
        completeAriaUseOnboarding()
        let nextLevel = min(10, AriaContextStore.shared.context.relationshipLevel + 1)
        AriaContextStore.shared.applyUpdates(["relationship_level": nextLevel])
        AriaContextStore.shared.addInsight("We started. First conversation.")
        rememberDurable("ARIA is a lifestyle coach — not a doctor, not a game. She reads Apple Health.")
    }

    /// Required user-facing Skip for the first-time tutorial. Not the DEBUG Skip All.
    func skipAriaFirstBond() {
        guard session.isInAriaFirstBond, !session.hasCompletedAriaUseOnboarding else { return }
        let turn = AriaFirstBond.skip(bondContext())
        if !turn.message.isEmpty {
            let reply = ChatMessage(
                id: AriaFirstBond.replyIDPrefix + UUID().uuidString,
                role: .trainer,
                content: turn.message,
                timestamp: Date(),
                confidence: 0.93,
                suggestedActions: [],
                coachAgent: AriaCoachAgent.aria.rawValue
            )
            chat.chatMessages.append(reply)
            beginStreamingReveal(for: reply.id, fullLength: reply.content.count)
        }
        chat.lastSuggestedActions = []
        completeAriaFirstBond()
        persistChatHistory()
    }

    /// Send a message through ARIA (remote when available, local fallback).
    func sendMessage(_ text: String, ariaPayload: String? = nil) async {
        guard !chat.isGeneratingResponse else { return }
        recordTutorial(.askedAria)
        if session.isInAriaFirstBond, !session.hasCompletedAriaUseOnboarding {
            let turn = AriaFirstBond.advance(
                beat: ariaFirstBondBeat,
                userText: text,
                context: bondContext()
            )
            if !(turn.finishes && turn.message.isEmpty) {
                let userMessage = ChatMessage(
                    id: UUID().uuidString,
                    role: .user,
                    content: text,
                    timestamp: Date()
                )
                chat.chatMessages.append(userMessage)
                chat.isGeneratingResponse = true
                try? await Task.sleep(nanoseconds: 380_000_000)
                let reply = ChatMessage(
                    id: AriaFirstBond.replyIDPrefix + UUID().uuidString,
                    role: .trainer,
                    content: turn.message,
                    timestamp: Date(),
                    confidence: 0.93,
                    suggestedActions: turn.replies,
                    coachAgent: AriaCoachAgent.aria.rawValue
                )
                chat.chatMessages.append(reply)
                chat.lastSuggestedActions = AriaFirstBond.repliesForDisplay(turn.replies)
                ariaFirstBondBeat = turn.next
                chat.isGeneratingResponse = false
                beginStreamingReveal(for: reply.id, fullLength: reply.content.count)
                persistChatHistory()
                if turn.finishes {
                    completeAriaFirstBond()
                }
                return
            }
            completeAriaFirstBond()
        }

        let userMessage = ChatMessage(
            id: UUID().uuidString,
            role: .user,
            content: text,
            timestamp: Date()
        )
        chat.chatMessages.append(userMessage)
        chat.isGeneratingResponse = true
        AriaContextStore.shared.noteUserTurn(text)
        let outbound = ariaPayload ?? text

        do {
            // Learn theme preference from chat ("train like Solo Leveling", locks, etc.).
            applyTrainingThemeIfDetected(from: outbound)
            // Learn voice dials ("be hype", "just the facts", "keep it short", …).
            applyVoicePreferenceIfDetected(from: outbound)
            // Learn partner/daughter/family support context from plain language.
            applySupportContextIfDetected(from: outbound)

            let plan = AriaCoachAgentRouter.plan(
                message: outbound,
                context: AriaCoachAgentRouter.context(pinned: chat.pinnedCoachAgent, activeTab: navigation.activeTab),
                signals: intentSignals(for: outbound)
            )
            chat.lastRoutedCoachAgent = plan.primary.kind
            chat.lastCoachWorkers = plan.workers

            var aria = try await AriaService.shared.sendMessage(
                outbound,
                store: self,
                localGenerator: responseGenerator,
                voiceMode: chat.ariaVoiceMode,
                agent: plan.primary.kind,
                agents: plan.backendIds
            )
            // Voice-first safety: a triage question stays open for exactly one
            // answer; anything else closes it.
            handleCardiacEmergencyResponse(aria)
            let safety = aria.safety ?? chat.ariaSafetySession
            chat.ariaSafetySession = safety
            pendingTriageTopic = safety?.isTriage == true ? safety?.replyTopic : nil
            let safetyTurn = safety != nil
                || (aria.guidanceBand.map { $0 != AriaSafetyBand.coach } ?? false)

            // Dummy already wove every worker into one causal reply. Tacking
            // supporting briefs on would double-speak and break the fill-in.
            // A safety reply never carries coaching underneath it.
            if !AriaService.shared.isTestReady, !safetyTurn {
                let extras = await AriaCoachAgentRouter.supportingBriefs(
                    plan: plan,
                    store: self,
                    primaryText: aria.message
                )
                if !extras.isEmpty {
                    aria.message += "\n\n" + extras.joined(separator: "\n")
                }
            }

            if !safetyTurn {
                aria.message = AriaSoulStore.shared.speak(aria.message)
            }
            chat.lastSuggestedActions = aria.suggestedActions ?? []
            AriaContextStore.shared.noteAriaUsedContext()

            // If ARIA built a session, surface it as today's plan.
            if let card = aria.toRichCardData(), card.type == .workoutPlan {
                adoptWorkoutFromRichCard(card)
            }

            // Harvest durable facts from this exchange (goal language, injuries, etc.).
            // Never from a safety turn — the backend skips memory there too.
            if !safetyTurn {
                harvestDurableMemory(userText: text, ariaText: aria.message)
            }

            let shaped = replyShape(prompt: text, response: aria)
            let trainerMessage = ChatMessage(
                id: UUID().uuidString,
                role: .trainer,
                content: aria.message,
                timestamp: Date(),
                richCard: aria.toRichCardData(),
                toolCallsMade: {
                    var tools = aria.toolCallsMade ?? []
                    if tools.isEmpty {
                        tools = plan.workers.map(\.kind.label)
                    }
                    if tools.isEmpty, let extra = aria.richCard?.toolCallsMade, !extra.isEmpty {
                        tools = extra
                    }
                    return tools.isEmpty ? nil : tools
                }(),
                confidence: aria.confidence,
                suggestedActions: aria.suggestedActions,
                memoryReference: aria.memoryReference,
                confidenceReason: aria.confidenceReason,
                coachAgent: plan.primary.kind.rawValue,
                replyShapeHeadline: shaped.chipLabel,
                replyShapeDetail: shaped.detail
            )
            chat.chatMessages.append(trainerMessage)
            beginStreamingReveal(for: trainerMessage.id, fullLength: trainerMessage.content.count)
            announceReplyForVoiceOver(trainerMessage.content)
            // Relationship check-in: right after a responsible resolution, or
            // held until escalation is achieved (see safetyEscalationAchieved).
            if let checkIn = safety?.checkIn {
                if checkIn.after == "resolution" {
                    pendingSafetyCheckIn = nil
                    postSafetyCheckIn(checkIn.message)
                } else {
                    pendingSafetyCheckIn = checkIn.message
                }
            }
        } catch {
            let errorMessage = ChatMessage(
                id: UUID().uuidString,
                role: .trainer,
                content: AriaService.shared.lastRemoteError
                    ?? "Forge couldn't complete that request. Try again in a moment.",
                timestamp: Date(),
                retryPrompt: text,
                retryPayload: ariaPayload
            )
            chat.chatMessages.append(errorMessage)
            announceReplyForVoiceOver("\(errorMessage.content) Try again is below the message.")
        }

        chat.isGeneratingResponse = false
        persistChatHistory()
    }

    /// "Try again" on a failed reply: removes the failure and the question it
    /// answered, then sends that question again as if newly asked.
    func retryFailedReply(id: String) async {
        guard !chat.isGeneratingResponse,
              let retry = Self.removingFailedTurn(chat.chatMessages, failedID: id) else { return }
        chat.chatMessages = retry.messages
        await sendMessage(retry.prompt, ariaPayload: retry.payload)
    }

    /// The transcript without a failed reply and the user turn just before it
    /// (when that turn asked the same question), plus what to resend. Nil
    /// when `failedID` isn't a failed reply.
    static func removingFailedTurn(
        _ messages: [ChatMessage],
        failedID: String
    ) -> (messages: [ChatMessage], prompt: String, payload: String?)? {
        guard let index = messages.firstIndex(where: { $0.id == failedID }),
              let prompt = messages[index].retryPrompt else { return nil }
        var kept = messages
        let payload = kept.remove(at: index).retryPayload
        if index > 0, kept[index - 1].role == .user, kept[index - 1].content == prompt {
            kept.remove(at: index - 1)
        }
        return (kept, prompt, payload)
    }

    /// VoiceOver already hears "ARIA is thinking"; this says the answer came.
    /// Skipped in voice mode, where ARIA speaks the reply herself.
    private func announceReplyForVoiceOver(_ text: String) {
        guard UIAccessibility.isVoiceOverRunning, !chat.ariaVoiceMode else { return }
        UIAccessibility.post(notification: .announcement, argument: "ARIA: \(text)")
    }

    /// Check-in bubbles carry this id prefix so voice never reads one back as
    /// "the reply" and tests can find them.
    static let safetyCheckInIDPrefix = "aria-safety-checkin-"

    static func isSafetyCheckIn(_ message: ChatMessage) -> Bool {
        message.id.hasPrefix(safetyCheckInIDPrefix)
    }

    /// Escalation achieved (the 911 / 988 / Poison Control call was placed):
    /// ARIA's voice turns off and the relationship check-in is posted.
    func safetyEscalationAchieved() {
        chat.ariaVoiceMode = false
        AriaVoiceSession.shared.stop()
        chat.ariaSafetySession = nil
        pendingTriageTopic = nil
        if let message = pendingSafetyCheckIn {
            pendingSafetyCheckIn = nil
            postSafetyCheckIn(message)
        }
    }

    func postSafetyCheckIn(_ message: String) {
        let checkIn = ChatMessage(
            id: Self.safetyCheckInIDPrefix + UUID().uuidString,
            role: .trainer,
            content: message,
            timestamp: Date()
        )
        chat.chatMessages.append(checkIn)
        chat.lastSuggestedActions = []
        persistChatHistory()
    }

    /// What shaped this reply — same helper Home / Dummy / remote all feed.
    private func replyShape(prompt: String, response: AriaResponse) -> ReplyShapeEngine.Shape {
        let picture = predictiveCoachPicture()
        let reason = (response.confidenceReason ?? "").lowercased()
        let tools = (response.toolCallsMade ?? []).joined(separator: " ").lowercased()
        let scoutUsed = reason.contains("evidence")
            || tools.contains("scout")
            || tools.contains("research")
        let estimate = response.message == PromptGuard.estimateLine
            || reason.contains("estimate")
        return ReplyShapeEngine.shape(
            prompt: prompt,
            ariaTags: picture.ariaTags,
            localFallback: AriaService.shared.isLocalFallback,
            scoutUsed: scoutUsed,
            estimate: estimate
        )
    }

    /// Lightweight durable-memory extraction — production-minded, no LLM required.
    private func harvestDurableMemory(userText: String, ariaText: String) {
        let lower = userText.lowercased()
        let patterns: [(String, String)] = [
            ("i want to", "User goal: "),
            ("my goal is", "User goal: "),
            ("i'm training for", "User goal: "),
            ("im training for", "User goal: "),
            ("i have a", "User note: "),
            ("i'm dealing with", "User note: "),
            ("im dealing with", "User note: "),
            ("injury", "Injury context: "),
            ("hurt my", "Injury context: "),
            ("prefer", "Preference: "),
            ("don't like", "Preference: "),
            ("do not like", "Preference: "),
        ]
        for (needle, prefix) in patterns {
            guard lower.contains(needle) else { continue }
            let snippet = String(userText.prefix(140))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            rememberDurable(prefix + snippet)
            break
        }
        let learned = ForgeExerciseDiscovery.learnEquipment(
            notes: profile.userProfile.equipmentNotes,
            from: userText
        )
        if learned != profile.userProfile.equipmentNotes {
            updateProfile(equipmentNotes: learned)
        }
        // Confidence tags from ARIA that look like standing truths.
        if ariaText.lowercased().contains("i'll remember") || ariaText.lowercased().contains("noted:") {
            rememberDurable("ARIA noted: " + String(ariaText.prefix(120)))
        }
    }

    /// One-shot ARIA insight for non-chat surfaces (e.g. Lifestyle cards, a
    /// tab's own focused "Ask ARIA" sheet). Uses the same remote-first path as
    /// `sendMessage` (with on-device fallback) but does NOT append to the main
    /// chat transcript. Returns nil only if both the remote call and local
    /// generation throw — callers should fall back to their existing local
    /// content in that case.
    ///
    /// `agent` defaults to the generalist; pass the tab's own specialist (e.g.
    /// `.sleep` from the Sleep tab) for a genuinely focused conversation
    /// instead of a generic one.
    func ariaInsight(prompt: String, voiceMode: Bool = false, agent: AriaCoachAgent = .aria) async -> AriaResponse? {
        try? await AriaService.shared.sendMessage(
            prompt,
            store: self,
            localGenerator: responseGenerator,
            voiceMode: voiceMode,
            mode: "insight",
            agent: agent
        )
    }

    /// Compresses pre-window history into a few "memory anchors" — what the user
    /// asked for, durable standing facts, live biometrics, and ARIA insights —
    /// instead of replaying the whole transcript on every turn.
    private func conversationMemoryAnchors() -> String? {
        var anchors: [String] = []

        // Always pin live biometrics so sleep/readiness/training stay tight.
        anchors.append(CrossZoneConsistency.memoryAnchorLine(for: CrossZoneConsistency.snapshot(from: self)))

        if !chat.durableMemoryAnchors.isEmpty {
            anchors.append(
                "Durable memory: " + chat.durableMemoryAnchors.prefix(6).joined(separator: " | ")
            )
        }

        let olderCount = max(0, chat.chatMessages.count - Self.recentTurnWindow)
        if olderCount > 0 {
            let older = chat.chatMessages.prefix(olderCount)
            let userThemes = older
                .filter { $0.role == .user }
                .suffix(3)
                .map { $0.content.prefix(110).trimmingCharacters(in: .whitespacesAndNewlines) }
            if !userThemes.isEmpty {
                anchors.append("Earlier the user asked about: " + userThemes.joined(separator: " | "))
            }
            anchors.append("\(olderCount) earlier turns omitted for brevity.")
        }

        let insights = AriaContextStore.shared.context.lastInsights.prefix(3)
        if !insights.isEmpty {
            anchors.append("Standing insights: " + insights.joined(separator: " | "))
        }

        return anchors.isEmpty ? nil : anchors.joined(separator: "\n")
    }

    /// The conversational slice that rides along with every remote ARIA call:
    /// recent turns verbatim, everything older compressed into anchors.
    func conversationContextPayload() -> ARIAContextPayload.ConversationDomain {
        let recent = chat.chatMessages.suffix(Self.recentTurnWindow).map {
            ARIAContextPayload.ConversationDomain.Turn(
                role: $0.role.rawValue,
                content: String($0.content.prefix(600))
            )
        }
        return .init(
            recentTurns: Array(recent),
            summary: conversationMemoryAnchors(),
            totalTurns: chat.chatMessages.count
        )
    }

    /// Train library → today's plan. Uses the same muscle overlay as chat.
    func adoptLibrarySession(for muscle: TargetMuscle) {
        let plan = AriaPlanEngine.evaluate(
            input: "\(muscle.label) workout",
            context: makeTrainerContext()
        )
        if plan.shouldPersistTheme {
            setTrainingTheme(plan.theme, source: "library")
        }
        workout.todayWorkout = plan.workoutPlan
    }

    func adoptCalisthenicsSession() {
        workout.todayWorkout = ExerciseLibrary.calisthenicsPlan(
            keepLight: health.readiness.overall > 0 && health.readiness.overall < 55,
            skipLegs: false
        )
    }

    /// Log a sport as part of today's session. Completed play also lands in history.
    func recordSportSession(name: String, minutes: Int, completed: Bool) {
        let slice = ExerciseLibrary.sportSession(named: name, minutes: minutes, completed: completed)
        if var today = workout.todayWorkout {
            let newMoves = slice.exercises.filter { move in
                !today.exercises.contains { $0.name.compare(move.name, options: .caseInsensitive) == .orderedSame }
            }
            if !newMoves.isEmpty {
                today.exercises.append(contentsOf: newMoves)
                today.duration += minutes
                workout.todayWorkout = today
            }
        } else {
            workout.todayWorkout = slice
        }
        if completed {
            let history = WorkoutHistory(
                id: UUID().uuidString,
                date: ISO8601DateFormatter().string(from: Date()),
                name: slice.name,
                type: .sportSpecific,
                duration: minutes,
                volume: 0,
                intensity: slice.intensity
            )
            health.workoutHistory.insert(history, at: 0)
        }
        rememberDurable("Sport: \(slice.name) · \(minutes) min")
        AriaContextStore.shared.addInsight(
            completed
                ? "Logged \(slice.name) for \(minutes) min."
                : "\(slice.name) is on today's session."
        )
    }

    /// Legacy method for backward compatibility - converts to async
    /// Builds a full `TrainerContext` including living ARIA tags/constraints + cycle.
    /// Read-only: safe from SwiftUI computed properties. Pass `query` on a chat
    /// turn so mentioned brand/generic names resolve into the medication layer.
    func makeTrainerContext(query: String? = nil) -> TrainerContext {
        let ctx = AriaContextStore.shared.context
        let cycleStore = MenstrualHealthStore.shared
        // Read-only by design: this is called from SwiftUI computed properties, and
        // mutating published cycle state from inside a view update is not allowed.
        // The cycle store is refreshed on launch, on Home's task, and after every log.
        let cycle: MenstrualCycleSnapshot? = {
            guard cycleStore.settings.enabled, cycleStore.settings.shareWithAria else { return nil }
            return cycleStore.snapshot
        }()
        let roster: [(settings: PartnerCycleSettings, snapshot: MenstrualCycleSnapshot)] =
            cycleStore.consentedPeople.compactMap { person in
                guard person.settings.enabled, person.settings.shareWithAria else { return nil }
                return (person.settings, cycleStore.personSnapshots[person.id] ?? .empty)
            }
        let activePerson = cycleStore.selectedPerson.flatMap { person in
            roster.first(where: { $0.settings.partnerName == person.settings.partnerName
                && $0.settings.supportRole == person.settings.supportRole })
        } ?? roster.first
        let medicationLayer: MedicationContextLayer = {
            guard MedicationPharmacy.shareWithAria else { return .empty }
            let healthNames: [String] = {
                guard HealthKitManager.shared.hasStructuredRecordsAccess,
                      let summary = HealthKitManager.shared.clinicalSummary else { return [] }
                return summary.ariaDomain().medications
            }()
            return MedicationContext.resolve(
                query: query,
                healthNames: healthNames,
                savedNames: MedicationPharmacy.savedNames()
            )
        }()
        return TrainerContext(
            userProfile: profile.userProfile,
            readiness: health.readiness,
            dailyMetrics: health.dailyMetrics,
            sleepData: health.sleepData,
            workoutHistory: health.workoutHistory,
            currentTime: Date(),
            conversationHistory: Array(chat.chatMessages.suffix(Self.recentTurnWindow)),
            totalMessageCount: chat.chatMessages.count,
            conversationSummary: conversationMemoryAnchors(),
            lifestyleTags: ctx.lifestyleTags,
            constraints: ctx.constraints
                + [AriaSoulStore.shared.liveDirective(
                    experience: profile.userProfile.experienceLevel.rawValue,
                    goals: profile.userProfile.fitnessGoals.map(\.rawValue) + profile.userProfile.fitnessGoals.map(\.label),
                    engagement: min(1, Double(chat.chatMessages.count) / 40.0)
                )]
                + clinicalConstraintLinesForAria(),
            cycleSnapshot: cycle,
            partnerCycleSnapshot: activePerson?.snapshot,
            partnerCycleSettings: activePerson?.settings,
            supportedPeople: roster,
            medicationLayer: medicationLayer
        )
    }

    /// Medicine names stay off the trainer path until Share medicine with ARIA is on.
    private func clinicalConstraintLinesForAria() -> [String] {
        let lines = HealthKitManager.shared.clinicalSummary?.ariaConstraintLines() ?? []
        guard MedicationPharmacy.shareWithAria else {
            return lines.filter { !$0.hasPrefix("clinical:medication:") }
        }
        return lines
    }
}
