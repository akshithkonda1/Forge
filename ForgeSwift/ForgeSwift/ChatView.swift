import Combine
import SwiftUI
import ForgeCore

/// Weekly sheet opens only after chat has a frame and the prep handoff is done.
enum ChatHandoffIdle {
    static func mayPresentWeeklyReview(firstChatFrameCommitted: Bool, handoffSettled: Bool) -> Bool {
        firstChatFrameCommitted && handoffSettled
    }
}

/// Next main-queue turn: the chat view's first frame has been committed.
enum ChatFirstFrame {
    @MainActor
    static func waitForCommit() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
    }
}

/// Legacy press style, kept for call sites outside the chat transcript.
/// Delegates to the shared `ForgePressStyle` (0.98, snap, Reduce Motion aware).
struct ScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ForgePressStyle().makeBody(configuration: configuration)
    }
}

/// Chat bubble silhouette: continuous corners, with the run's last bubble
/// carrying a tighter "tail" corner on the speaker's side.
struct ChatBubbleShape: Shape {
    let isTrainer: Bool
    var hasTail: Bool = true

    func path(in rect: CGRect) -> Path {
        let radius: CGFloat = 20
        let tailRadius: CGFloat = hasTail ? 6 : radius
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: radius,
            bottomLeadingRadius: isTrainer ? tailRadius : radius,
            bottomTrailingRadius: isTrainer ? radius : tailRadius,
            topTrailingRadius: radius,
            style: .continuous
        )
        return shape.path(in: rect)
    }
}

struct ChatView: View {
    @EnvironmentObject var store: AppStore
    @StateObject private var speech = SpeechManager()
    @StateObject private var ariaContext = AriaContextStore.shared

    @State private var inputText:         String = ""
    @State private var isTyping:          Bool   = false
    @State private var showVoiceOrb:      Bool   = false
    @State private var showQuickActions:  Bool   = true
    @State private var ariaMood:          ARIAMood = .focused
    @State private var swipeReplyTarget:  ChatMessage? = nil
    @State private var showContextInspector = false
    @State private var proactiveInsight: String?
    @ObservedObject private var weeklyReview = WeeklyAriaReviewStore.shared
    /// Settle before the weekly review auto-presents (see onAppear).
    private static let weeklyReviewSettleNanos: UInt64 = 1_500_000_000
    /// Pending auto-present for the weekly review. Cancelled on disappear: the
    /// sheet belongs to MainTabView, so it must not open over another tab after
    /// Chat is gone. Created on first appear; state keeps it across re-appears.
    @State private var weeklyReviewAutoPresenter: WeeklyAriaReviewAutoPresenter? = nil

    // Cancellable timers for transient UI so nothing fires after teardown.
    @State private var proactiveInsightTask:  Task<Void, Never>? = nil
    @State private var sendTask: Task<Void, Never>? = nil
    @State private var weeklyReviewPresentTask: Task<Void, Never>? = nil

    @FocusState private var isInputFocused: Bool
    @Environment(\.scenePhase) private var scenePhase

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Animation that collapses to nil under Reduce Motion.
    private func motion(_ animation: Animation) -> Animation? {
        reduceMotion ? nil : animation
    }

    private var hasTopCards: Bool {
        weeklyReview.isDue || (proactiveInsight != nil && ariaContext.shouldBeProactive())
    }

    var body: some View {
        ZStack {
            // ── Background ──────────────────────────────────────
            ChatBackground(mood: ariaMood)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // ── Header ──────────────────────────────────────
                ChatHeaderView(
                    mood:              ariaMood,
                    onAvatarLongPress: { showContextInspector = true }
                )

                AriaCardiacEmergencyBanner()
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                // ── Messages (banners scroll with the transcript) ─
                MessageListView(
                    isTyping:         $isTyping,
                    showQuickActions: $showQuickActions,
                    ariaMood:         ariaMood,
                    swipeReply:       $swipeReplyTarget,
                    onQuickAction:    sendMessage,
                    onVoiceTap:       startVoiceCapture,
                    onReaction:       { messageId, emoji in
                        Task {
                            await FeedbackService.shared.processReaction(
                                userId: ariaContext.context.userId,
                                messageId: messageId,
                                reaction: emoji
                            )
                        }
                    },
                    onReactionBurst:  { _ in }
                ) {
                    transcriptTopCards
                }

                // Reply preview
                if let target = swipeReplyTarget {
                    ReplyPreviewBar(message: target) {
                        withAnimation(motion(ForgeMotion.snappy)) { swipeReplyTarget = nil }
                    }
                }

                // ── Input ────────────────────────────────────────
                ChatInputAreaView(
                    inputText:        $inputText,
                    isTyping:         $isTyping,
                    isInputFocused:   $isInputFocused,
                    showQuickActions: $showQuickActions,
                    mood:             ariaMood,
                    replyTarget:      swipeReplyTarget,
                    onSend:           sendMessage,
                    onMicTap: startVoiceCapture
                )
            }

            // ── Voice Orb Overlay ─────────────────────────────────
            if showVoiceOrb {
                VoiceOrbOverlay(
                    speech:      speech,
                    mood:        ariaMood,
                    isShowing:   $showVoiceOrb,
                    onRecognized: { text in
                        AriaVoiceSession.shared.markThinking()
                        sendMessage(text)
                    },
                    onCancel: {
                        speech.cancel()
                        AriaVoiceSession.shared.stop()
                        withAnimation(motion(ForgeMotion.gentle)) { showVoiceOrb = false }
                    }
                )
                .zIndex(100)
                .forgeTransition(.opacity.combined(with: .move(edge: .bottom)))
            }

        }
        .animation(motion(ForgeMotion.gentle), value: showVoiceOrb)
        .animation(motion(ForgeMotion.smooth), value: swipeReplyTarget?.id)
        .sheet(isPresented: $showContextInspector) {
            ContextInspectorView(
                contextStore: ariaContext,
                richContext: ariaContext.buildRichContext(from: store)
            )
        }
        .onAppear {
            ariaMood = ARIAMood.derive(
                readiness: store.health.readiness.overall,
                sleepScore: SleepData.lastNight(in: store.health.sleepData)?.score
            )
            speech.conversationalMood = ariaMood
            ariaContext.updateProfile(
                goals: store.profile.userProfile.fitnessGoals.map(\.label)
            )
            Task { await store.syncChatHistoryFromCloud() }
            proactiveInsightTask?.cancel()
            proactiveInsightTask = Task { @MainActor in
                let insight = await AriaService.shared.fetchProactiveMessage(store: store)
                guard !Task.isCancelled else { return }
                proactiveInsight = insight
            }
            consumePendingHomeHandoff()
            presentWeeklyReviewWhenChatIdle()
            store.startAriaFirstBondIfNeeded()
            if store.session.isInAriaFirstBond {
                showQuickActions = true
            }
        }
        .onChange(of: store.session.hasMetAria) { _, met in
            // Meet ARIA finished while Chat is up: the first schedule (onAppear)
            // was skipped under the meet screen, so run the normal one now.
            if met { weeklyReviewAutoPresenter?.meetAriaFinished() }
        }
        .onChange(of: weeklyReview.showSheet) { _, showing in
            weeklyReviewAutoPresenter?.sheetShowingChanged(showing)
        }
        .onChange(of: store.chat.ariaPendingChatPrompt) { _, _ in
            tryConsumeHandoff()
        }
        .onChange(of: store.chat.pendingIntimacySession) { _, _ in
            tryConsumeHandoff()
        }
        .onChange(of: store.chat.ariaVoiceLaunch) { _, _ in
            tryConsumeHandoff()
        }
        .onChange(of: store.health.readiness.overall) { _, val in
            withAnimation(motion(ForgeMotion.smooth)) {
                ariaMood = ARIAMood.derive(
                    readiness: val,
                    sleepScore: SleepData.lastNight(in: store.health.sleepData)?.score
                )
            }
        }
        .onChange(of: ariaMood) { _, mood in
            speech.conversationalMood = mood
        }
        .onDisappear {
            // Nothing should keep running once chat is off-screen.
            speech.cancel()
            AriaVoiceSession.shared.stop()
            proactiveInsightTask?.cancel()
            weeklyReviewAutoPresenter?.chatDisappeared()
            sendTask?.cancel()
            weeklyReviewPresentTask?.cancel()
            isTyping = false
            showVoiceOrb = false
        }
        .onChange(of: speech.recognizedText) { _, text in
            guard !text.isEmpty else { return }
            inputText = text
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                AriaNeuralVoiceGate.shared.refreshCatalog()
                Task { await store.refreshDailyData() }
            }
        }
        .onChange(of: store.chat.chatMessages.count) { _, _ in
            announceNewReply()
        }
    }

    /// Tells VoiceOver that ARIA's reply has landed. Skipped in voice mode, where
    /// the reply is spoken aloud already, and for restored history.
    private func announceNewReply() {
        guard UIAccessibility.isVoiceOverRunning,
              !store.chat.ariaVoiceMode,
              let last = store.chat.chatMessages.last,
              last.role == .trainer,
              let text = AriaReplyAnnouncement.text(for: last.content, sentAt: last.timestamp) else { return }
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    /// Weekly evaluation still opens when it is due. It waits until the first
    /// chat frame has committed and leftover prep ingest has finished — not
    /// a fixed delay, which still landed inside the same 3s sample window.
    private func presentWeeklyReviewWhenChatIdle() {
        if let existing = weeklyReviewAutoPresenter {
            existing.chatAppeared()
            return
        }
        let presenter = WeeklyAriaReviewAutoPresenter(
            delayNanoseconds: Self.weeklyReviewSettleNanos,
            showSheet: weeklyReview.$showSheet.eraseToAnyPublisher(),
            isEligible: { [store = self.store] in
                store.session.hasMetAria && store.navigation.activeTab == .chat
            },
            present: {
                weeklyReviewPresentTask?.cancel()
                weeklyReviewPresentTask = Task { @MainActor in
                    await ChatFirstFrame.waitForCommit()
                    guard !Task.isCancelled else { return }
                    await store.waitUntilPrepHandoffSettled()
                    guard !Task.isCancelled else { return }
                    let idle = ChatHandoffIdle.mayPresentWeeklyReview(
                        firstChatFrameCommitted: true,
                        handoffSettled: store.prepHandoffSettled
                    )
                    guard idle,
                          store.session.hasMetAria,
                          store.navigation.activeTab == .chat else { return }
                    weeklyReview.considerPresenting()
                }
            }
        )
        weeklyReviewAutoPresenter = presenter
        presenter.chatAppeared()
    }

    // ── Transcript top cards ──────────────────────────────────────

    @ViewBuilder
    private var transcriptTopCards: some View {
        if hasTopCards {
            VStack(spacing: ForgeLayout.rowGap) {
                if weeklyReview.isDue {
                    weeklyReviewBanner
                }
                if let insight = proactiveInsight, ariaContext.shouldBeProactive() {
                    ProactiveCardView(
                        insight: insight,
                        relationshipLevel: ariaContext.context.relationshipLevel,
                        actionTitle: "Ask about this",
                        onTap: { sendMessage("Tell me more about: \(insight)") }
                    )
                }
            }
            .padding(.horizontal, ForgeLayout.screenInset)
            .padding(.top, ForgeLayout.screenTop)
            .padding(.bottom, ForgeLayout.blockGap)
        }
    }


    private var weeklyReviewBanner: some View {
        Button {
            weeklyReview.showSheet = true
        } label: {
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: "calendar.badge.clock", tint: .ember)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("Your weekly evaluation is ready")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(2)
                    Text("Five questions. ARIA keeps your answers in mind when it coaches you.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                .layoutPriority(1)
                Spacer(minLength: FDS.Spacing.xs)
                Image(systemName: "chevron.right")
                    .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                    .foregroundStyle(Color.textMuted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: ForgeUX.minTap)
            .forgeContentCard(tint: .ember, padding: ForgeLayout.compactCardPadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityHint("Opens the weekly evaluation")
    }

    /// Home / tab → chat bridge (prompt + optional one-shot voice orb).
    private func tryConsumeHandoff() {
        guard store.chat.ariaPendingChatPrompt != nil
                || store.chat.ariaVoiceLaunch
                || store.chat.pendingIntimacySession != nil else { return }
        consumePendingHomeHandoff()
    }

    private func consumePendingHomeHandoff() {
        let result = ARIAChatHandoff.consume(
            .init(
                pendingPrompt: store.chat.ariaPendingChatPrompt,
                voiceLaunch: store.chat.ariaVoiceLaunch,
                intimacySession: store.chat.pendingIntimacySession
            )
        )
        store.chat.ariaPendingChatPrompt = nil
        store.chat.ariaVoiceLaunch = false
        store.chat.pendingIntimacySession = nil

        if result.startVoice {
            startVoiceCapture()
        }

        if let session = result.intimacySession {
            store.seedIntimacyConversation(session)
            showQuickActions = true
            return
        }

        if let prompt = result.prompt {
            inputText = prompt
            if result.autoSend {
                sendTask?.cancel()
                sendTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                    sendMessage(prompt)
                }
            }
        }
    }

    private func startVoiceCapture() {
        speech.conversationalMood = ariaMood
        withAnimation(motion(ForgeMotion.gentle)) { showVoiceOrb = true }
        AriaVoiceSession.shared.start(store: store, speech: speech)
    }

    // ── Send ──────────────────────────────────────────────────────

    func sendMessage(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !isTyping, !store.chat.isGeneratingResponse else { return }

        // "Call 911" / "Call or text 988" / "Call Poison Control" during a
        // safety session place the call instead of chatting about it. That is
        // escalation achieved: voice off, then the relationship check-in.
        if store.chat.ariaSafetySession != nil, let number = AriaSafetyDialer.number(forAction: trimmed) {
            ForgeHaptics.play(.press)
            AriaSafetyDialer.dial(number)
            speech.cancel()
            withAnimation(motion(ForgeMotion.gentle)) { showVoiceOrb = false }
            store.safetyEscalationAchieved()
            return
        }

        ForgeHaptics.play(.press)

        if trimmed.lowercased().contains("not feeling") {
            withAnimation(motion(ForgeMotion.smooth)) { ariaMood = .pushed }
        }

        inputText = ""
        isTyping = true
        showQuickActions = store.session.isInAriaFirstBond
        swipeReplyTarget = nil
        proactiveInsight = nil

        sendTask?.cancel()
        if store.chat.ariaVoiceMode || showVoiceOrb {
            let safetyTurn = AriaService.shared.decidesSafetyOnDevice(trimmed, store: store)
            AriaVoiceSession.shared.start(store: store, speech: speech, captureMic: false, onDevice: safetyTurn)
            AriaVoiceSession.shared.markThinking()
        }
        sendTask = Task {
            await store.sendMessage(trimmed)
            guard !Task.isCancelled else { return }
            isTyping = false
            if store.session.isInAriaFirstBond { showQuickActions = true }
            // Voice-first safety: a triage question or an emergency turns
            // ARIA's voice on by itself, on this iPhone's own voice; triage
            // listens for the answer once the question has been asked.
            let safety = store.chat.ariaSafetySession
            if let safety, safety.wantsVoice {
                store.chat.ariaVoiceMode = true
                withAnimation(motion(ForgeMotion.gentle)) { showVoiceOrb = true }
                AriaVoiceSession.shared.start(store: store, speech: speech, captureMic: false, onDevice: true)
                if safety.isTriage {
                    AriaVoiceSession.shared.listenAfterSpeaking()
                }
            }
            if store.chat.ariaVoiceMode || showVoiceOrb || AriaVoiceSession.shared.isActive,
               let reply = store.chat.chatMessages.last(where: {
                   $0.role == .trainer && !AppStore.isSafetyCheckIn($0)
               }) {
                let spoken = AriaResponse(proseSummary: reply.content, message: reply.content)
                if safety?.isResolved == true {
                    // Responsible resolution: say it, then voice turns off.
                    // The check-in bubble is already posted under the reply.
                    store.chat.ariaVoiceMode = false
                    withAnimation(motion(ForgeMotion.gentle)) { showVoiceOrb = false }
                    AriaVoiceSession.shared.speakAndEnd(spoken)
                } else {
                    AriaVoiceSession.shared.speakChatReply(spoken)
                }
            }
        }
    }
}

/// Flat page. ARIA's mood shows in the content (accent on the mark and
/// chips), not as washes behind the conversation.
struct ChatBackground: View {
    let mood: ARIAMood

    var body: some View {
        Color.background
    }
}
