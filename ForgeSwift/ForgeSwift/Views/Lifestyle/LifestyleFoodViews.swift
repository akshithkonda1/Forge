import SwiftUI
import ForgeCore

// MARK: - Budget

/// What is left today, from the user's targets and Apple Health intake. nil
/// before Health has reported, so a pick never pretends to know.
struct FoodBudget: Equatable {
    let kcalLeft: Int?
    let proteinGap: Int?

    @MainActor
    static func today(vm: LifestyleViewModel, store: AppStore) -> FoodBudget {
        guard let stats = vm.healthStats else { return FoodBudget(kcalLeft: nil, proteinGap: nil) }
        let targets = store.lifestyleTargets
        return FoodBudget(
            kcalLeft: targets.calorieTarget - stats.totalCalories,
            proteinGap: targets.proteinGrams - Int(stats.protein)
        )
    }
}

// MARK: - ARIA's pick

/// One recipe ARIA picked for right now, why, and (when ARIA has answered)
/// ARIA's own line. The recipe opens on tap; the card has one action.
struct AriaFoodPickCard: View {
    let pick: FoodPick
    var note: String?
    var accent: Color = .ember
    let onOpen: (HomeMeal) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(title: "ARIA's pick") {
                ARIAIdentityMark(state: .idle, mood: .energized, size: 18, amplitude: 0.2)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text(pick.meal.name)
                    .font(ForgeType.title)
                    .foregroundStyle(Color.textPrimary)
                    .forgeWrapping()
                Text(pick.reason)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
                if let note, !note.isEmpty {
                    Text(note)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .forgeWrapping()
                }
            }
            ForgeTextLink(title: "See the recipe", accent: accent) {
                onOpen(pick.meal)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeContentCard(tint: accent)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Option chips

/// The option row on a food segment: one selected at a time, wrapping at large
/// text sizes, each chip a 44 pt target.
struct FoodOptionChips<Option: FoodOption>: View {
    @Binding var selection: Option
    var accent: Color = .ember

    var body: some View {
        ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.interactiveChipLineGap) {
            ForEach(Option.allCases) { option in
                ForgeChipButton(
                    label: option.label,
                    icon: option.icon,
                    energy: accent,
                    selected: option == selection
                ) {
                    selection = option
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Options")
    }
}

// MARK: - Treats

/// Life → Treats: curated dessert recipes, ARIA's pick for what's left today,
/// and options for light, no-bake and date-night treats.
struct LifestyleTreatsView: View {
    @ObservedObject var vm: LifestyleViewModel
    @EnvironmentObject var store: AppStore
    @State private var option: TreatOption = .all
    @State private var selected: HomeMeal?

    private static let accent = Color.emberLight

    private var treats: [HomeMeal] {
        HomeTreats.all
            .filter { option.matches($0) }
            .sorted { ($0.calories, $0.id) < ($1.calories, $1.id) }
    }

    private var pick: FoodPick? {
        let budget = FoodBudget.today(vm: vm, store: store)
        return AriaFoodPicker.pick(
            from: HomeTreats.all.filter { option.matches($0) },
            kcalLeft: budget.kcalLeft,
            proteinGap: budget.proteinGap,
            ranking: .lightness,
            dayIndex: AriaFoodPicker.dayIndex()
        )
    }

    var body: some View {
        let list = treats
        return VStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
            if let pick {
                AriaFoodPickCard(
                    pick: pick,
                    note: vm.ariaFoodNotes[pick.meal.id],
                    accent: Self.accent
                ) { selected = $0 }
                .task(id: pick.meal.id) {
                    await vm.refreshAriaFoodNote(for: pick, occasion: "treat", store: store)
                }
            }

            FoodOptionChips(selection: $option, accent: Self.accent)

            if list.isEmpty {
                ForgeEmptyNote(
                    title: "No treats match",
                    message: "Try another option.",
                    systemImage: "birthday.cake",
                    tint: Self.accent
                )
                .forgeContentCard(tint: Self.accent)
            } else {
                VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                    ForgeCardHeader(title: "\(list.count) treat\(list.count == 1 ? "" : "s")")
                    LazyVStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                        ForEach(list) { meal in
                            Button {
                                selected = meal
                            } label: {
                                MealRowCard(meal: meal)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Opens the recipe")
                        }
                    }
                }
                .forgeContentCard()
            }
        }
        .sheet(item: $selected) { meal in
            MealDetailSheet(meal: meal, vm: vm)
        }
    }
}
