import Combine
import Foundation
import SwiftUI
import ForgeCore

/// Weekly ARIA evaluation. The chat tab is for conversation; this is the
/// interview that actually collects standing context — energy, sleep, body,
/// next-week focus — and files it on-device plus `/ai/weekly-review`.
@MainActor
final class WeeklyAriaReviewStore: ObservableObject {
    static let shared = WeeklyAriaReviewStore()

    @Published var isDue = false
    @Published var showSheet = false
    @Published var isSubmitting = false
    @Published var lastSummary: String?
    @Published var answers: [String: String] = [:]

    let questions: [(id: String, prompt: String, hint: String)] = [
        ("energy", "How has your energy been this week?", "Low, mixed, or high — and what changed it."),
        ("sleep", "How did you actually sleep?", "Hours are optional. Quality and schedule matter more."),
        ("body", "Anything hurting, lingering, or off?", "Injuries, illness, cycle, stress. Empty is fine."),
        ("focus", "What should next week be about?", "Strength, recovery, consistency, or just showing up."),
        ("remember", "What should Forge remember about you?", "A preference, a constraint, a goal."),
        ("mood", "How has your mood actually been this week?", "Happy, flat, or Gollum-mode — this week, not your whole life."),
        ("social", "Did you want people around, or space?", "Seeing family vs hiding out both count."),
    ]

    static let openNotification = Notification.Name("forge.openWeeklyAria")

    private static let lastCompletedKey = "forge.aria.weekly.completed"
    private static let snoozedKey = "forge.aria.weekly.snoozed"

    private init() {
        refreshDue()
    }

    func refreshDue() {
        let cadence = AriaCompanionPreferencesStore.load().checkInCadence
        guard let interval = cadence.interval else {
            isDue = false
            return
        }
        guard let last = UserDefaults.standard.object(forKey: Self.lastCompletedKey) as? Date else {
            isDue = true
            return
        }
        isDue = Date().timeIntervalSince(last) >= interval
    }

    func considerPresenting() {
        refreshDue()
        guard isDue, !isSnoozedToday() else { return }
        showSheet = true
    }

    func snoozeUntilTomorrow() {
        UserDefaults.standard.set(Date(), forKey: Self.snoozedKey)
        showSheet = false
    }

    private func isSnoozedToday() -> Bool {
        guard let snoozed = UserDefaults.standard.object(forKey: Self.snoozedKey) as? Date else {
            return false
        }
        return Calendar.current.isDateInToday(snoozed)
    }

    func submit(store: AppStore) async {
        isSubmitting = true
        defer { isSubmitting = false }

        let cleaned = Dictionary(questions.map { q in
            (q.id, answers[q.id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        }, uniquingKeysWith: { first, _ in first })

        var facts: [String] = []
        if let energy = cleaned["energy"], !energy.isEmpty { facts.append("Weekly energy: \(energy)") }
        if let sleep = cleaned["sleep"], !sleep.isEmpty { facts.append("Weekly sleep: \(sleep)") }
        if let body = cleaned["body"], !body.isEmpty { facts.append("Body note: \(body)") }
        if let focus = cleaned["focus"], !focus.isEmpty { facts.append("Next-week focus: \(focus)") }
        if let remember = cleaned["remember"], !remember.isEmpty { facts.append(remember) }
        if let mood = cleaned["mood"], !mood.isEmpty { facts.append("Weekly mood: \(mood)") }
        if let social = cleaned["social"], !social.isEmpty { facts.append("Weekly social: \(social)") }

        let source = "weekly-checkin"
        for (kind, text) in cleaned where !text.isEmpty {
            AriaKnowledgeLedgerStore.file(AriaKnowledgeFact(
                category: .weSpokeAbout,
                kind: "weekly_\(kind)",
                summary: text,
                source: source
            ))
        }
        if let mood = cleaned["mood"], let score = WeeklyMoodScale.score(from: mood) {
            AriaKnowledgeLedgerStore.file(AriaKnowledgeFact(
                category: .weSpokeAbout,
                kind: "weekly_mood",
                summary: String(format: "%.0f", score),
                source: source
            ))
            AriaKnowledgeLedgerStore.file(AriaKnowledgeFact(
                category: .inferences,
                kind: "weekly_mood_shift",
                summary: score <= 3
                    ? "This week is a withdrawal week — QoL mind weight should go gentle."
                    : "This week has lift — protect what's working.",
                source: source
            ))
        }

        let summary: String
        if facts.isEmpty {
            summary = "Weekly check-in logged. Nothing new to remember this time."
        } else {
            summary = "Weekly evaluation — " + facts.prefix(3).joined(separator: "; ") + "."
        }

        if let remote = await postReview(answers: cleaned) {
            lastSummary = remote.summary
            for fact in remote.facts { store.rememberDurable(fact) }
        } else {
            lastSummary = summary
            for fact in facts { store.rememberDurable(fact) }
        }

        UserDefaults.standard.set(Date(), forKey: Self.lastCompletedKey)
        isDue = false
        showSheet = false
        answers = [:]

        let opener = lastSummary.map {
            "I just finished this week's evaluation. \($0) Let's go deeper on whatever still needs a look."
        } ?? summary
        store.openChat(with: opener, voice: false)
    }

    private struct RemoteResult {
        let summary: String
        let facts: [String]
    }

    private func postReview(answers: [String: String]) async -> RemoteResult? {
        let url = AriaService.shared.baseURL.appendingPathComponent("ai/weekly-review")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = ["phase": "submit", "answers": answers]
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        guard let (data, response) = try? await ForgeAPI.send(request),
              (200...299).contains(response.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let summary = json["summary"] as? String ?? ""
        let facts = json["facts"] as? [String] ?? []
        return RemoteResult(summary: summary, facts: facts)
    }
}

/// Delayed auto-present for the weekly review, kept out of `ChatView` so the
/// cancel and "already shown" rules can be tested without sleeping.
///
/// The caller keeps the returned task and cancels it on disappear. After the
/// delay the review only auto-presents if the task is still live and the sheet
/// was neither showing at schedule time nor shown (then dismissed) in between.
/// `isEligible` is checked once more at fire time: ChatView passes "Meet ARIA
/// is finished and Chat is the active tab", so nothing auto-presents under or
/// before the first-meet screen. `present` is `WeeklyAriaReviewStore.considerPresenting`, so the due and
/// snooze rules are unchanged.
@MainActor
enum WeeklyAriaReviewAutoPresent {
    typealias Sleep = @Sendable (UInt64) async throws -> Void

    static let defaultSleep: Sleep = { try await Task.sleep(nanoseconds: $0) }

    @discardableResult
    static func schedule(
        afterNanoseconds delay: UInt64,
        showSheet: AnyPublisher<Bool, Never>,
        sleep: @escaping Sleep = defaultSleep,
        isEligible: @escaping @MainActor () -> Bool = { true },
        present: @escaping @MainActor () -> Void
    ) -> Task<Void, Never> {
        // Subscribe now, not inside the task: `showSheet` is a current-value
        // publisher, so an already-open sheet is seen right away, and any
        // open during the delay is recorded even if it is dismissed again.
        let seen = ShownFlag()
        let subscription = showSheet.sink { isShowing in
            if isShowing { seen.value = true }
        }
        return Task { @MainActor in
            defer { subscription.cancel() }
            do {
                try await sleep(delay)
            } catch {
                return
            }
            guard !Task.isCancelled, !seen.value, isEligible() else { return }
            present()
        }
    }

    private final class ShownFlag {
        var value = false
    }
}

struct WeeklyAriaReviewSheet: View {
    @ObservedObject var review = WeeklyAriaReviewStore.shared
    @EnvironmentObject var store: AppStore
    /// Observed so ARIA's context (habits, life tags) redraws when it changes.
    @ObservedObject private var ariaContext = AriaContextStore.shared
    private var lastHabit: DeepHabit? { ariaContext.context.deepHabits.first }
    private var pendingHabit: TriedHabit? { HabitFeedbackStore.pendingFeedback() }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: FDS.Spacing.lg) {
                    Text("Once a week ARIA sits down and actually asks — not a score, a conversation. Answers stay in your context on this device and, when the backend is up, on your account.")
                        .font(ForgeFont.sans(14, relativeTo: .subheadline))
                        .foregroundStyle(Color.textSecondary)

                    // Last habit breaker + outcome — closes the loop you asked for
                    if let habit = lastHabit {
                        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
                            HStack(spacing: FDS.Spacing.sm) {
                                Image(systemName: habit.category.icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.ember)
                                Text("Last habit: \(habit.title)").font(FDS.TypeScale.Dynamic.caption).foregroundStyle(Color.ember)
                            }
                            Text(habit.breaker).font(ForgeFont.sans(13, relativeTo: .footnote)).foregroundStyle(Color.textPrimary)
                            Text(habit.evidence).font(ForgeFont.sans(11, relativeTo: .caption2)).foregroundStyle(Color.textTertiary)
                            if let pending = pendingHabit, pending.habitId == habit.id {
                                Text("You tried this — did it work? Answer in Wellbeing → Today's Loop.")
                                    .font(FDS.TypeScale.Dynamic.micro).foregroundStyle(Color.success)
                            } else if let tried = HabitFeedbackStore.tried().first(where: { $0.habitId == habit.id && $0.feedback != nil }) {
                                Text(tried.feedback == "yeah" ? "You said it worked ✓" : "You said it was too big — next breaker will be smaller")
                                    .font(FDS.TypeScale.Dynamic.micro).foregroundStyle(tried.feedback == "yeah" ? Color.success : Color.warning)
                            }
                        }
                        .padding(FDS.Spacing.md).background(Color.ember.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: FDS.Radius.md))
                        .overlay { RoundedRectangle(cornerRadius: FDS.Radius.md).stroke(Color.ember.opacity(0.15), lineWidth: 1) }
                    }

                    ForEach(review.questions, id: \.id) { question in
                        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
                            Text(question.prompt)
                                .font(ForgeType.bodyStrong)
                                .foregroundStyle(Color.textPrimary)
                            Text(question.hint)
                                .font(ForgeFont.sans(12, relativeTo: .caption))
                                .foregroundStyle(Color.textTertiary)
                            TextField("Your answer", text: Binding(
                                get: { review.answers[question.id] ?? "" },
                                set: { review.answers[question.id] = $0 }
                            ), axis: .vertical)
                            .lineLimit(2...5)
                            .padding(FDS.Spacing.md)
                            .background(Color.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: FDS.Radius.md))
                        }
                    }

                    Button {
                        Task { await review.submit(store: store) }
                    } label: {
                        HStack {
                            if review.isSubmitting { ProgressView().tint(.white) }
                            Text(review.isSubmitting ? "Saving…" : "Save and talk with ARIA")
                                .font(FDS.TypeScale.Dynamic.headline)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, FDS.Spacing.lg)
                        .background(Color.ember)
                        .clipShape(RoundedRectangle(cornerRadius: FDS.Radius.md))
                    }
                    .disabled(review.isSubmitting)
                }
                .padding(FDS.Spacing.lg)
            }
            .background(Color.background)
            .navigationTitle("Weekly evaluation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Later") { review.snoozeUntilTomorrow() }
                }
            }
        }
    }
}
