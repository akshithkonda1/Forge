import SwiftUI
import ForgeCore

// MARK: - Transcript

/// One transcript row, with the run position computed once for the whole list.
private struct TranscriptRowModel: Identifiable {
    var id: String { message.id }
    let index: Int
    let message: ChatMessage
    let position: ChatTranscriptChrome.RunPosition
}

struct MessageListView<TopContent: View>: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var isTyping:          Bool
    @Binding var showQuickActions:  Bool
    let ariaMood:      ARIAMood
    @Binding var swipeReply: ChatMessage?
    let onQuickAction:    (String) -> Void
    var onVoiceTap: (() -> Void)? = nil
    var onReaction: ((String, String) -> Void)? = nil
    let onReactionBurst:  (CGPoint) -> Void
    /// Cards that scroll away with the transcript (weekly review, proactive insight).
    let topContent: TopContent
    /// Edge scrolling, not an id. A lazy transcript does not create the
    /// off-screen bottom marker, so `scrollTo("bottom")` can miss.
    @State private var scrollPosition = ScrollPosition(edge: .bottom)

    init(
        isTyping: Binding<Bool>,
        showQuickActions: Binding<Bool>,
        ariaMood: ARIAMood,
        swipeReply: Binding<ChatMessage?>,
        onQuickAction: @escaping (String) -> Void,
        onVoiceTap: (() -> Void)? = nil,
        onReaction: ((String, String) -> Void)? = nil,
        onReactionBurst: @escaping (CGPoint) -> Void,
        @ViewBuilder topContent: () -> TopContent
    ) {
        _isTyping = isTyping
        _showQuickActions = showQuickActions
        self.ariaMood = ariaMood
        _swipeReply = swipeReply
        self.onQuickAction = onQuickAction
        self.onVoiceTap = onVoiceTap
        self.onReaction = onReaction
        self.onReactionBurst = onReactionBurst
        self.topContent = topContent()
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            // LazyVStack is the scroll content. An eager stack around it
            // would measure every bubble before the first paint.
            LazyVStack(spacing: 0) {
                topContent
                if store.chat.chatMessages.isEmpty {
                    ChatEmptyStateView(mood: ariaMood, onQuickActionTap: onQuickAction, onVoiceTap: onVoiceTap)
                } else {
                    let messages = store.chat.chatMessages
                    let rows = transcriptRows(messages)
                    ForEach(rows) { row in
                        messageRow(row)
                            .padding(.horizontal, ForgeLayout.screenInset)
                            .padding(.top, row.index == 0 ? FDS.Spacing.sm : 0)
                    }

                    if isTyping {
                        TypingIndicatorView(mood: ariaMood)
                            .id("typing")
                            .padding(.top, typingTopGap(messages))
                            .padding(.horizontal, ForgeLayout.screenInset)
                            .transition(.opacity)
                    }

                    Color.clear
                        .frame(height: 1)
                        .padding(.bottom, FDS.Spacing.lg)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.bottom)
        .scrollPosition($scrollPosition)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: store.chat.chatMessages.count) { _, _ in scrollToBottom() }
        .onChange(of: isTyping) { _, typing in if typing { scrollToBottom() } }
        .onChange(of: store.chat.streamingVisibleCount) { _, _ in
            if store.chat.streamingMessageId != nil { scrollToBottom(animated: false) }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            scrollToBottom(animated: false)
        }
    }

    private func transcriptRows(_ messages: [ChatMessage]) -> [TranscriptRowModel] {
        let turns = messages.map {
            ChatTranscriptChrome.Turn(date: $0.timestamp, isTrainer: $0.role == .trainer)
        }
        let positions = ChatTranscriptChrome.runPositions(in: turns)
        return zip(messages.indices, zip(messages, positions)).map { index, pair in
            TranscriptRowModel(index: index, message: pair.0, position: pair.1)
        }
    }

    @ViewBuilder
    private func messageRow(_ row: TranscriptRowModel) -> some View {
        let msg = row.message
        let position = row.position
        VStack(spacing: 0) {
            if position.startsNewDay {
                DateSeparatorView(date: msg.timestamp)
                    .padding(.top, row.index == 0 ? 0 : ForgeLayout.sectionGap)
                    .padding(.bottom, ForgeLayout.sectionGap)
            }
            MessageBubbleView(
                message:         msg,
                mood:            ariaMood,
                onSwipeReply:    { withAnimation(reduceMotion ? nil : ForgeMotion.smooth) { swipeReply = msg } },
                onReaction:      onReaction,
                onReactionBurst: onReactionBurst,
                displayedContent: store.visibleContent(for: msg),
                isLastInRun:     position.isLast,
                onRetry:         msg.retryPrompt == nil ? nil : {
                    Task { await store.retryFailedReply(id: msg.id) }
                }
            )
            .padding(.top, ChatTranscriptChrome.bubbleTopGap(index: row.index, position: position))
        }
        .id(msg.id)
        .animation(streamAnimation, value: streamTick(for: msg))
    }

    private var streamAnimation: Animation? {
        reduceMotion ? nil : Animation.linear(duration: 0.05)
    }

    /// Only the message being streamed reacts to the reveal counter.
    private func streamTick(for msg: ChatMessage) -> Int {
        store.chat.streamingMessageId == msg.id ? store.chat.streamingVisibleCount : 0
    }

    private func typingTopGap(_ messages: [ChatMessage]) -> CGFloat {
        ChatTranscriptChrome.typingTopGap(lastIsTrainer: messages.last.map { $0.role == .trainer })
    }

    private func scrollToBottom(animated: Bool = true) {
        if animated && !reduceMotion {
            withAnimation(.easeOut(duration: 0.26)) { scrollPosition.scrollTo(edge: .bottom) }
        } else {
            scrollPosition.scrollTo(edge: .bottom)
        }
    }
}

struct DateSeparatorView: View {
    var date: Date = Date()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        // Same fields, in the reader's regional order ("Sat 13 Dec" in the UK).
        formatter.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return formatter
    }()

    private var label: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return Self.dayFormatter.string(from: date)
    }

    private var hairline: some View {
        Rectangle()
            .fill(Color.barHairline)
            .frame(height: 0.5)
    }

    var body: some View {
        HStack(spacing: ForgeLayout.rowGap) {
            hairline
            Text(label)
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .tracking(0.5)
                .lineLimit(1)
                .fixedSize()
            hairline
        }
        .padding(.horizontal, FDS.Spacing.sm)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Message bubble

struct MessageBubbleView: View {
    let message:          ChatMessage
    let mood:             ARIAMood
    let onSwipeReply:     () -> Void
    var onReaction:       ((String, String) -> Void)? = nil
    let onReactionBurst:  (CGPoint) -> Void
    /// When set (streaming reveal), shows a progressive substring of the message.
    var displayedContent: String? = nil
    /// Last bubble of a same-speaker run: carries the avatar and the tail.
    var isLastInRun:      Bool = true
    /// Set for a failed ARIA reply: shows "Try again" under the bubble.
    var onRetry:          (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showTimestamp   = false
    @State private var showReactions   = false
    @State private var selectedReact:  String? = nil
    @State private var dragOffset:     CGFloat = 0
    @State private var replyTriggered  = false

    var isTrainer: Bool { message.role == .trainer }
    private var isHighConfidence: Bool { (message.confidence ?? 0) >= 0.85 }
    private var bodyText: String { displayedContent ?? message.content }
    private var isCompact: Bool { typeSize.isAccessibilitySize }
    private var sideReserve: CGFloat { isCompact ? 24 : 52 }
    private var avatarSize: CGFloat { 28 }
    private var speaker: String { isTrainer ? "ARIA" : "You" }
    private var richCardLeading: CGFloat { isTrainer && !isCompact ? 36 : 0 }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter
    }()

    private let reactions: [(emoji: String, label: String)] = [
        ("🔥", "Fire"), ("💪", "Strong"), ("✅", "Got it"),
        ("😤", "Let's go"), ("🎯", "Locked in"), ("❤️", "Love")
    ]

    private func motion(_ animation: Animation) -> Animation? {
        reduceMotion ? nil : animation
    }

    private var hasProvenance: Bool {
        guard isTrainer else { return false }
        let hasTools = !(message.toolCallsMade ?? []).isEmpty
        return message.memoryReference != nil
            || hasTools
            || message.replyShapeHeadline != nil
            || isHighConfidence
    }

    var body: some View {
        VStack(alignment: isTrainer ? .leading : .trailing, spacing: 0) {
            bubbleRow

            if let card = message.richCard {
                RichCardView(card: card)
                    .padding(.top, FDS.Spacing.sm)
                    .padding(.leading, richCardLeading)
            }

            if showReactions {
                reactionBar
                    .padding(.top, FDS.Spacing.xs)
            }
        }
        .frame(maxWidth: .infinity, alignment: isTrainer ? .leading : .trailing)
        .contextMenu {
            Button {
                UIPasteboard.general.string = message.content
                ForgeHaptics.play(.success)
            } label: { Label("Copy", systemImage: "doc.on.doc") }

            Button {
                withAnimation(motion(ForgeMotion.smooth)) { showReactions.toggle() }
            } label: { Label("React", systemImage: "face.smiling.fill") }

            Button {
                onSwipeReply()
            } label: { Label("Reply", systemImage: "arrowshape.turn.up.left.fill") }

            Button {
                withAnimation(motion(ForgeMotion.snappy)) { showTimestamp.toggle() }
            } label: { Label("Show Time", systemImage: "clock") }
        }
    }

    // MARK: Row

    private var bubbleRow: some View {
        HStack(alignment: .bottom, spacing: FDS.Spacing.sm) {
            if !isTrainer { Spacer(minLength: sideReserve) }

            if isTrainer && !isCompact {
                avatarSlot
            }

            bubbleColumn

            if isTrainer { Spacer(minLength: sideReserve) }
        }
    }

    @ViewBuilder
    private var avatarSlot: some View {
        if isLastInRun {
            ARIAIdentityMark(
                state: .idle,
                mood: mood,
                size: avatarSize,
                amplitude: 0.15
            )
        } else {
            Color.clear.frame(width: avatarSize, height: 1)
        }
    }

    private var bubbleColumn: some View {
        VStack(alignment: isTrainer ? .leading : .trailing, spacing: FDS.Spacing.xs) {
            swipeableBubble

            if let onRetry {
                ForgeTextLink(title: "Try again", action: onRetry)
                    .accessibilityHint("Sends your last question to ARIA again")
            }

            if hasProvenance {
                ChatProvenanceFooter(
                    memory: message.memoryReference,
                    tools: message.toolCallsMade ?? [],
                    replyHeadline: message.replyShapeHeadline,
                    replyDetail: message.replyShapeDetail,
                    isHighConfidence: isHighConfidence,
                    confidenceReason: message.confidenceReason
                )
            }

            if showTimestamp {
                timestampRow
                    .transition(.opacity)
            }

            if let reaction = selectedReact {
                ForgeChip(label: "\(reaction) You reacted", energy: .steel)
                    .transition(.opacity)
            }
        }
    }

    // MARK: Bubble

    private var bubbleShape: ChatBubbleShape {
        ChatBubbleShape(isTrainer: isTrainer, hasTail: isLastInRun)
    }

    /// ARIA speaks as text on the page. Your messages sit in one quiet well.
    @ViewBuilder
    private var bubbleBackground: some View {
        if ChatTranscriptChrome.usesPageText(isTrainer: isTrainer) {
            Color.clear
        } else {
            Color.surfaceHover
        }
    }

    @ViewBuilder
    private var bubbleStroke: some View {
        if !isTrainer {
            bubbleShape.stroke(Color.borderHairline, lineWidth: ForgeUX.hairline)
        }
    }

    private var bubbleButton: some View {
        Button {
            withAnimation(motion(ForgeMotion.smooth)) { showTimestamp.toggle() }
            ForgeHaptics.play(.selection)
        } label: {
            Text(bodyText)
                .font(HomeType.body)
                .foregroundStyle(isTrainer ? Color.textPrimary : Color.white)
                .lineSpacing(4)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, FDS.Spacing.lg)
                .padding(.vertical, FDS.Spacing.md)
                .background(bubbleBackground)
                .clipShape(bubbleShape)
                .overlay(bubbleStroke)
        }
        .buttonStyle(.plain)
        .textSelection(.enabled)
        .accessibilityLabel("\(speaker): \(bodyText)")
        .accessibilityHint("Shows the time sent")
        .accessibilityValue(showTimestamp ? Self.timeFormatter.string(from: message.timestamp) : "")
        .accessibilityAction(named: "Reply") { onSwipeReply() }
    }

    private var swipeableBubble: some View {
        ZStack(alignment: isTrainer ? .trailing : .leading) {
            // Reply icon revealed on swipe
            Image(systemName: "arrowshape.turn.up.left.fill")
                .font(.system(size: FDS.Icon.sm))
                .foregroundStyle(mood.accentColor.opacity(min(1.0, abs(dragOffset) / 44.0)))
                .scaleEffect(min(1.2, abs(dragOffset) / 36.0))
                .offset(x: isTrainer ? 8 : -8)
                .accessibilityHidden(true)

            bubbleButton
                .offset(x: dragOffset)
                .gesture(swipeGesture)
        }
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { v in
                let d = isTrainer ? max(0, min(64, v.translation.width))
                                  : min(0, max(-64, v.translation.width))
                dragOffset = d
                if abs(d) > 38 && !replyTriggered {
                    replyTriggered = true
                    ForgeHaptics.play(.selection)
                    onSwipeReply()
                }
            }
            .onEnded { _ in
                withAnimation(motion(ForgeMotion.snappy)) { dragOffset = 0 }
                replyTriggered = false
            }
    }

    private var timestampRow: some View {
        HStack(spacing: FDS.Spacing.xs) {
            Text(Self.timeFormatter.string(from: message.timestamp))
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
            if !isTrainer {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: FDS.Icon.xxs))
                    .foregroundStyle(Color.vitality.opacity(0.75))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, FDS.Spacing.xs)
    }

    // MARK: Reactions

    private var reactionBar: some View {
        HStack(spacing: FDS.Spacing.xs) {
            ForEach(reactions, id: \.emoji) { r in
                reactionButton(r)
            }
        }
        .padding(FDS.Spacing.xs)
        .background(Color.surfaceElevated, in: Capsule())
        .overlay(Capsule().stroke(Color.chipBorder, lineWidth: ForgeUX.hairline))
        .shadow(color: Color.black.opacity(0.2), radius: 6, y: 2)
        .forgeTransition(.opacity.combined(with: .scale(scale: 0.97, anchor: isTrainer ? .bottomLeading : .bottomTrailing)))
    }

    private func reactionButton(_ r: (emoji: String, label: String)) -> some View {
        let isSelected = selectedReact == r.emoji
        return Button {
            withAnimation(motion(ForgeMotion.snappy)) {
                selectedReact = selectedReact == r.emoji ? nil : r.emoji
                showReactions = false
            }
            if selectedReact == r.emoji {
                onReaction?(message.id, r.emoji)
            }
            ForgeHaptics.play(.selection)
        } label: {
            Text(r.emoji)
                .forgeEmojiFont(size: 20)
                .accessibilityHidden(true)
                .frame(minWidth: ForgeUX.minTap, minHeight: ForgeUX.minTap)
                .background(isSelected ? mood.accentColor.opacity(0.2) : Color.clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle(scale: 0.92))
        .accessibilityLabel(r.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Provenance footer

/// One quiet footer under a trainer bubble: what ARIA remembered, which data
/// it used, how the reply was shaped and how sure it was. Regrouped from four
/// separate lines; nothing is dropped.
struct ChatProvenanceFooter: View {
    var memory: String? = nil
    var tools: [String] = []
    var replyHeadline: String? = nil
    var replyDetail: String? = nil
    var isHighConfidence: Bool = false
    var confidenceReason: String? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var memoryExpanded = false
    @State private var confidenceExpanded = false

    private var toolsLine: String {
        "ARIA used your data · " + tools.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
            ForgeFlowLayout(spacing: FDS.Spacing.xs, lineSpacing: FDS.Spacing.xs) {
                if let memory {
                    memoryChip(memory)
                }
                if isHighConfidence {
                    confidenceChip
                }
                if let replyHeadline {
                    ReplyShapeChip(headline: replyHeadline, detail: replyDetail)
                }
            }

            if memoryExpanded, let memory {
                detailText(memory)
            }
            if confidenceExpanded, let reason = confidenceReason, !reason.isEmpty {
                detailText(reason)
            }
            if !tools.isEmpty {
                detailText(toolsLine, color: Color.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detailText(_ text: String, color: Color = Color.textSecondary) -> some View {
        Text(text)
            .font(HomeType.micro)
            .foregroundStyle(color)
            .forgeWrapping()
            .padding(.horizontal, FDS.Spacing.xs)
    }

    private func memoryChip(_ memory: String) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : ForgeMotion.smooth) { memoryExpanded.toggle() }
        } label: {
            ForgeChip(label: memory, icon: "clock.arrow.circlepath", energy: .steel)
                .forgeTapOutset(vertical: ForgeLayout.chipTapOutset)
        }
        .buttonStyle(ForgePressStyle(scale: 0.96))
        .accessibilityLabel(memory)
        .accessibilityHint(memoryExpanded ? "Hides the full note" : "Shows the full note")
    }

    @ViewBuilder
    private var confidenceChip: some View {
        let chip = ForgeChip(label: "High confidence", icon: "checkmark.seal", energy: .steel, selected: true)
        if let reason = confidenceReason, !reason.isEmpty {
            Button {
                withAnimation(reduceMotion ? nil : ForgeMotion.smooth) { confidenceExpanded.toggle() }
            } label: {
                chip.forgeTapOutset(vertical: ForgeLayout.chipTapOutset)
            }
            .buttonStyle(ForgePressStyle(scale: 0.96))
            .accessibilityHint(confidenceExpanded ? "Hides the reason" : "Shows why ARIA is confident")
        } else {
            chip
        }
    }
}

// MARK: - Reply preview

/// Reply context shown just above the composer. No band of its own: it sits
/// on the screen background with an ember rule, a micro label, a one-line
/// excerpt and a 44 pt dismiss target.
struct ReplyPreviewBar: View {
    let message: ChatMessage
    let onDismiss: () -> Void
    var isTrainer: Bool { message.role == .trainer }

    var body: some View {
        HStack(spacing: ForgeLayout.rowGap) {
            Capsule()
                .fill(Color.ember)
                .frame(width: 3)
                .padding(.vertical, FDS.Spacing.xs)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                Text(isTrainer ? "Replying to ARIA" : "Replying to yourself")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.ember)
                Text(message.content)
                    .font(HomeType.label)
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
            }
            .layoutPriority(1)

            Spacer(minLength: FDS.Spacing.xs)

            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: FDS.Icon.lg))
                    .foregroundStyle(Color.textTertiary)
                    .frame(minWidth: ForgeUX.minTap, minHeight: ForgeUX.minTap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(ForgePressStyle(scale: 0.94))
            .accessibilityLabel("Cancel reply")
        }
        .padding(.horizontal, ForgeLayout.screenInset)
        .padding(.top, FDS.Spacing.sm)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Typing indicator

/// ARIA thinking, set on the page like her replies. The dots move only while
/// she is replying, and rest under Reduce Motion, off-screen, or in the background.
struct TypingIndicatorView: View {
    let mood: ARIAMood
    @EnvironmentObject var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var isOnscreen = true

    private var workerLabels: [String] {
        store.chat.lastCoachWorkers.map(\.label)
    }

    private var paused: Bool {
        ChatTranscriptChrome.Thinking.isClockPaused(
            reduceMotion: reduceMotion,
            sceneActive: scenePhase == .active,
            onscreen: isOnscreen
        )
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: FDS.Spacing.sm) {
            if !typeSize.isAccessibilitySize {
                ARIAIdentityMark(state: .processing, mood: mood, size: 28, amplitude: 0.4)
                    .environment(\.forgeMinimalAnimation, paused)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
                statusBlock
                TimelineView(
                    .animation(
                        minimumInterval: ChatTranscriptChrome.Thinking.tickInterval,
                        paused: paused
                    )
                ) { context in
                    dots(at: context.date.timeIntervalSinceReferenceDate)
                }
            }

            Spacer(minLength: typeSize.isAccessibilitySize ? 24 : 52)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(ChatTranscriptChrome.Thinking.accessibilityLabel(workerLabels: workerLabels))
        .onAppear {
            isOnscreen = true
            UIAccessibility.post(notification: .announcement, argument: "ARIA is thinking")
        }
        .onDisappear { isOnscreen = false }
        .onScrollVisibilityChange { isOnscreen = $0 }
    }

    @ViewBuilder
    private var statusBlock: some View {
        let workers = store.chat.lastCoachWorkers
        VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
            Text(ChatTranscriptChrome.Thinking.status(workerLabels: workerLabels))
                .font(HomeType.label)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            if !workers.isEmpty {
                ForgeFlowLayout(spacing: FDS.Spacing.xs, lineSpacing: FDS.Spacing.xs) {
                    ForEach(workers) { worker in
                        ForgeChip(
                            label: worker.label,
                            icon: worker.kind.icon,
                            energy: worker.kind.accent,
                            selected: true
                        )
                    }
                }
            }
        }
    }

    private func dots(at time: TimeInterval) -> some View {
        HStack(spacing: FDS.Spacing.sm) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(mood.accentColor.opacity(0.85))
                    .frame(width: 6, height: 6)
                    .offset(y: paused ? 0 : sin(time * 4 + Double(index) * 0.9) * 2)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Reply shape chip

/// Tap-to-expand honesty chip. Names the living signals that bent this turn.
struct ReplyShapeChip: View {
    let headline: String
    var detail: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false

    private var hasDetail: Bool { !(detail ?? "").isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
            Button {
                withAnimation(reduceMotion ? nil : Animation.easeInOut(duration: 0.18)) { expanded.toggle() }
            } label: {
                ForgeChip(label: headline, icon: "point.3.connected.trianglepath.dotted", energy: .steel)
                    .forgeTapOutset(vertical: ForgeLayout.chipTapOutset)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(headline)
            .accessibilityHint(hasDetail ? "Shows what shaped this reply" : "Shows the full note")
            .accessibilityValue(expanded ? (detail ?? "") : "")

            if expanded {
                VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                    Text(headline)
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .font(HomeType.micro)
                            .foregroundStyle(Color.textTertiary)
                            .lineSpacing(2)
                            .forgeWrapping()
                    }
                }
                .padding(.horizontal, FDS.Spacing.xs)
                .accessibilityHidden(true)
            }
        }
    }
}
