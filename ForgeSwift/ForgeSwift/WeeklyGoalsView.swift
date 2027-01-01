import SwiftUI
import ForgeCore

/// Where the weekly goals live on this phone. They never leave it.
enum WeeklyGoalStore {
    static let key = "forge.weeklyGoals.v1"

    private static let decoder = JSONDecoder()
    private static let encoder = JSONEncoder()

    static func load(from defaults: UserDefaults = .standard) -> WeeklyGoals {
        guard let data = defaults.data(forKey: key),
              let goals = try? decoder.decode(WeeklyGoals.self, from: data) else { return WeeklyGoals() }
        // Decoding does not go through the clamping init, so clamp here.
        return WeeklyGoals(sessions: goals.sessions, minutes: goals.minutes)
    }

    static func save(_ goals: WeeklyGoals, to defaults: UserDefaults = .standard) {
        guard let data = try? encoder.encode(goals) else { return }
        defaults.set(data, forKey: key)
    }
}

/// The two steppers behind "Set a goal". Zero means no goal.
struct WeeklyGoalsSheet: View {
    @Binding var goals: WeeklyGoals
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: sessionsBinding, in: 0...WeeklyGoals.maxSessions) {
                        Text(goals.sessions == 0 ? "Sessions: no goal" : "Sessions: \(goals.sessions) a week")
                            .font(HomeType.body)
                    }
                    Stepper(value: minutesBinding, in: 0...WeeklyGoals.maxMinutes, step: WeeklyGoals.minutesStep) {
                        Text(goals.minutes == 0 ? "Active minutes: no goal" : "Active minutes: \(goals.minutes) a week")
                            .font(HomeType.body)
                    }
                } footer: {
                    Text("Pick what feels doable. Progress counts your last seven days, and a goal never expires or breaks.")
                }
            }
            .navigationTitle("Weekly goals")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private var sessionsBinding: Binding<Int> {
        Binding(get: { goals.sessions }, set: { goals = WeeklyGoals(sessions: $0, minutes: goals.minutes) })
    }

    private var minutesBinding: Binding<Int> {
        Binding(get: { goals.minutes }, set: { goals = WeeklyGoals(sessions: goals.sessions, minutes: $0) })
    }
}
