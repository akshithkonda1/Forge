import SwiftUI
import ForgeCore

struct SleepPersonalizationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var hkService: HealthKitSleepService
    @EnvironmentObject var store: AppStore
    @State private var draft = UserSleepProfile()
    @State private var activeScheduleGoal: ScheduleGoal? = ScheduleGoalStore.load()

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
                    Text("Your chronotype shapes scoring, goals, sunrise, and smart wake.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()

                    if let goal = activeScheduleGoal {
                        scheduleGoalCard(goal)
                    }

                    chronotypeCard
                    profileFieldsCard
                }
                .forgeScreenInsets(top: FDS.Spacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .forgeScreenBackground(accent: .steel)
            .navigationTitle("Sleep Profile")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                draft = hkService.userProfile
                activeScheduleGoal = ScheduleGoalStore.load()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(Color.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        ForgeHaptics.play(.success)
                        hkService.updateProfile(draft)
                        SleepNeedBaselineStore.save(draft.sleepNeedBaselineHours)
                        if !store.health.sleepData.isEmpty {
                            Task {
                                let rescored = await hkService.fetchRecentSleepData(days: 14)
                                store.mergeSleepDataLocally(rescored)
                            }
                        }
                        dismiss()
                    }
                    .foregroundStyle(Color.steel)
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func scheduleGoalCard(_ goal: ScheduleGoal) -> some View {
        let target = ScheduleCorrector.clockLabel(goal.targetWakeHour)
        let shift = Int(goal.maxShiftMinutesPerNight.rounded())
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("WAKE TARGET", meta: target, metaColor: .ember, tint: .ember)
            Text("ARIA is ratcheting tonight's bedtime by up to \(shift) min per night toward waking at \(target).")
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            ForgeTextLink(title: "Clear wake target", accent: .steel) {
                ForgeHaptics.play(.selection)
                ScheduleGoalStore.clear()
                activeScheduleGoal = nil
            }
            .accessibilityHint("Removes your active wake schedule target")
        }
        .forgeContentCard(tint: .ember)
    }

    private var chronotypeCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Chronotype", meta: draft.chronotype.displayName, metaColor: .steel, tint: .steel)
            VStack(spacing: ForgeLayout.tileGap) {
                ForEach(Chronotype.allCases) { type in
                    chronotypeRow(type)
                }
            }
        }
        .forgeContentCard(tint: .steel)
    }

    private func chronotypeRow(_ type: Chronotype) -> some View {
        let isSelected = draft.chronotype == type
        let targetSummary = "\(EnergySchedule.durationLabel(type.targetSleepHours)) target · wake \(EnergySchedule.clockLabel(type.idealWakeHour))"
        return Button {
            ForgeHaptics.play(.selection)
            draft.chronotype = type
        } label: {
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: type.icon, tint: isSelected ? .steel : .textTertiary)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(type.displayName)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(2)
                    Text(type.tagline)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                    Text(targetSummary)
                        .font(HomeType.micro)
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? Color.steel : Color.textTertiary)
                        .forgeWrapping()
                }
                .layoutPriority(1)
                Spacer(minLength: FDS.Spacing.xs)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: FDS.Icon.lg))
                        .foregroundStyle(Color.steel)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, FDS.Spacing.sm)
            .padding(.horizontal, FDS.Spacing.md)
            .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                    .fill(isSelected ? Color.steel.opacity(0.12) : Color.wellFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                    .stroke(
                        isSelected ? Color.steel.opacity(0.45) : Color.wellBorder,
                        lineWidth: ForgeUX.hairline
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle(scale: 0.985))
        .forgeAnimation(ForgeMotion.snappy, value: draft.chronotype)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint("Sets your chronotype")
    }

    private var profileFieldsCard: some View {
        let baselineHours = draft.sleepNeedBaselineHours ?? SleepNeedParts.defaultBaseline
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(
                "SLEEP NEED & COACHING",
                meta: draft.sleepNeedBaselineHours == nil ? "Estimated" : "Custom",
                metaColor: .steel,
                tint: .steel
            )

            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                Text("Your sleep need baseline")
                    .font(HomeType.label)
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                Text("Tonight's need is baseline + load + short stretch − naps, kept between 7 and 9 hours. You can override the baseline.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
                Stepper(
                    value: Binding(
                        get: { baselineHours },
                        set: { draft.sleepNeedBaselineHours = $0 }
                    ),
                    in: SleepNeedParts.clampMin...SleepNeedParts.clampMax,
                    step: 0.25
                ) {
                    Text(EnergySchedule.durationLabel(baselineHours))
                        .font(HomeType.status)
                        .monospacedDigit()
                        .foregroundStyle(Color.textPrimary)
                        .contentTransition(.numericText())
                }
                .tint(.steel)
                .frame(minHeight: ForgeUX.minTap)
                .forgeWell()
                .accessibilityLabel("Sleep need baseline")
                .accessibilityValue(EnergySchedule.durationLabel(baselineHours))

                if draft.sleepNeedBaselineHours != nil {
                    ForgeTextLink(title: "Reset to estimated baseline", accent: .steel) {
                        ForgeHaptics.play(.selection)
                        draft.sleepNeedBaselineHours = nil
                    }
                    .accessibilityHint("Uses your estimated sleep need instead of a custom baseline")
                }
            }

            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                Text("Coaching personality")
                    .font(HomeType.label)
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                TextField("e.g. direct, encouraging, data-focused", text: $draft.personality)
                    .accessibilityLabel("Coaching personality")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textPrimary)
                    .tint(.steel)
                    .submitLabel(.done)
                    .frame(minHeight: ForgeUX.minTap - 2 * ForgeLayout.tilePadding)
                    .forgeWell()
            }

            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                Text("Lifestyle notes")
                    .font(HomeType.label)
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                TextEditor(text: $draft.notes)
                    .accessibilityLabel("Lifestyle notes")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textPrimary)
                    .tint(.steel)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 90)
                    .forgeWell()
            }
        }
        .forgeContentCard(tint: .steel)
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        FlowResult(in: proposal.replacingUnspecifiedDimensions().width, subviews: subviews, spacing: spacing).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = FlowResult(in: bounds.width, subviews: subviews, spacing: spacing)
        for (i, sv) in subviews.enumerated() {
            sv.place(at: CGPoint(x: bounds.minX + result.positions[i].x, y: bounds.minY + result.positions[i].y), proposal: .unspecified)
        }
    }
    struct FlowResult {
        var size: CGSize = .zero; var positions: [CGPoint] = []
        init(in maxWidth: CGFloat, subviews: Subviews, spacing: CGFloat) {
            var x: CGFloat = 0; var y: CGFloat = 0; var lineH: CGFloat = 0
            for sv in subviews {
                let sz = sv.sizeThatFits(.unspecified)
                if x + sz.width > maxWidth && x > 0 { x = 0; y += lineH + spacing; lineH = 0 }
                positions.append(CGPoint(x: x, y: y))
                lineH = max(lineH, sz.height); x += sz.width + spacing
            }
            size = CGSize(width: maxWidth, height: y + lineH)
        }
    }
}
