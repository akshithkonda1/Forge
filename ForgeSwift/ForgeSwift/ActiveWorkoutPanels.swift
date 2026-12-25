import SwiftUI
import ForgeCore

// MARK: - Shared bottom panel

/// One surface recipe for the Set Logger and the Pain Logger: a scrim, a
/// continuous top-rounded elevated panel, a real drag-to-dismiss on the
/// grabber and a scroll fallback so fixed content never runs off a small
/// phone. The scrim ignores the safe area; the panel respects it, so the
/// tab bar never covers its actions.
private struct WorkoutBottomPanel<Content: View, Footer: View>: View {
    let onCancel: () -> Void
    let content: Content
    let footer: Footer

    init(
        onCancel: @escaping () -> Void,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.onCancel = onCancel
        self.content = content()
        self.footer = footer()
    }

    private var panelShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: FDS.Radius.xxl,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: FDS.Radius.xxl,
            style: .continuous
        )
    }

    private var padded: some View {
        content
            .padding(.horizontal, ForgeLayout.cardPadding)
            .padding(.top, FDS.Spacing.xs)
            .padding(.bottom, ForgeLayout.blockGap)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var grabber: some View {
        Capsule()
            .fill(Color.chipBorder)
            .frame(width: 36, height: 4)
            .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap / 2)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 12).onEnded { value in
                    if value.translation.height > 60 { onCancel() }
                }
            )
            .accessibilityHidden(true)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.background.opacity(0.72)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { onCancel() }
                .accessibilityHidden(true)

            VStack(spacing: 0) {
                grabber
                ViewThatFits(in: .vertical) {
                    padded
                    ScrollView(showsIndicators: false) { padded }
                }
                Rectangle()
                    .fill(Color.barHairline)
                    .frame(height: 0.5)
                    .accessibilityHidden(true)
                footer
                    .padding(.horizontal, ForgeLayout.cardPadding)
                    .padding(.top, FDS.Spacing.sm)
                    .padding(.bottom, ForgeLayout.blockGap)
            }
            .frame(maxWidth: .infinity)
            .background(panelShape.fill(Color.surfaceElevated))
            .overlay(panelShape.stroke(Color.wellBorder, lineWidth: ForgeUX.hairline))
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { onCancel() }
        }
    }
}

private extension WorkoutBottomPanel where Footer == EmptyView {
    init(onCancel: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.init(onCancel: onCancel, content: content) { EmptyView() }
    }
}

// MARK: - Auto-reg strip

struct AutoRegStrip: View {
    let recommendation: SetRecommendation
    var units: MeasurementSystem = .imperial

    /// Status map applied locally: met is vitality, on track steel, a
    /// moderate pull-back amber, a stop or swap the miss steel.
    private var tone: Color {
        switch recommendation.primaryAction {
        case .increaseLoad, .addReps: return .vitality
        case .hold: return .steel
        case .decreaseLoad, .reduceReps, .extendRest, .deload: return .amber
        case .substitute, .stopExercise: return ForgeProgressChrome.miss
        }
    }

    private var deltaLabel: String {
        TrainingWeight.delta(recommendation.weightDelta, units)
    }

    var body: some View {
        HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
            ForgeIconWell(systemImage: recommendation.primaryAction.icon, tint: tone)
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                ForgeCardHeader(title: "ARIA AUTO-REG") {
                    if recommendation.weightDelta != 0 {
                        ForgeChip(label: deltaLabel, energy: tone, selected: true)
                    }
                }
                Text(recommendation.rationale)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
            .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeWell()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Substitution banner

struct SubstitutionBanner: View {
    let target: ExerciseDefinition
    let reason: String
    let onApply: () -> Void
    let onDismiss: () -> Void

    private var card: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: "arrow.triangle.swap", tint: .steel)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("ARIA SUGGESTS A SWAP")
                        .forgeSectionLabel(tint: .steel)
                        .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                        .accessibilityAddTraits(.isHeader)
                    Text("\(reason) — try \(target.name)")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                ForgeIconButton(
                    systemImage: "xmark",
                    accent: .steel,
                    accessibilityLabel: "Dismiss swap suggestion",
                    tinted: false,
                    action: onDismiss
                )
            }
            ForgeSecondaryButton(
                title: "Swap to \(target.name)",
                icon: "checkmark.circle.fill",
                accent: .steel,
                action: onApply
            )
        }
        .forgeContentCard(tint: .steel, padding: ForgeLayout.compactCardPadding)
    }

    var body: some View {
        VStack(spacing: 0) {
            card
                .padding(.horizontal, ForgeLayout.screenInset)
                .padding(.top, FDS.Spacing.sm)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Set logger

struct SetLoggerPanel: View {
    let exercise: Exercise
    let definition: ExerciseDefinition?
    let currentSet: Int
    let recommendation: SetRecommendation
    @Binding var proposedReps: Int
    @Binding var proposedWeight: Int
    @Binding var proposedRPE: Int
    /// The user's units; weights are stored in pounds either way.
    var units: MeasurementSystem = .imperial
    var previousBestWeight: Int = 0
    let onConfirm: () -> Void
    let onCancel:  () -> Void

    private var isLivePR: Bool {
        exercise.weight != nil && proposedWeight > previousBestWeight && proposedWeight > 0
    }

    private func rpeLabel(_ r: Int) -> String {
        switch r {
        case 1...3: return "Easy"
        case 4...5: return "Moderate"
        case 6...7: return "Hard"
        case 8: return "Very Hard"
        case 9: return "Max Effort"
        default: return "All Out"
        }
    }

    /// Effort ramp: steel while easy, amber at moderate, ember when hard.
    private func rpeColor(_ r: Int) -> Color {
        if r <= 4 { return .steel }
        if r <= 7 { return .amber }
        return .ember
    }

    private var headerRow: some View {
        HStack(alignment: .center, spacing: ForgeLayout.rowGap) {
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                HStack(spacing: FDS.Spacing.sm) {
                    Text("SET \(currentSet) OF \(exercise.sets)")
                        .forgeSectionLabel(tint: .ember)
                        .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                        .accessibilityAddTraits(.isHeader)
                    if isLivePR {
                        ForgeVibeChip(label: "New PR", energy: .amber)
                    }
                }
                Text(exercise.name)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ForgeIconButton(
                systemImage: "xmark",
                accent: .textSecondary,
                accessibilityLabel: "Cancel set logging",
                tinted: false,
                action: onCancel
            )
        }
    }

    private var rationaleRow: some View {
        HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
            Image(systemName: recommendation.primaryAction.icon)
                .font(.system(size: FDS.Icon.sm, weight: .semibold))
                .foregroundStyle(recommendation.primaryAction.tone)
                .accessibilityHidden(true)
            Text(recommendation.rationale)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeWell(padding: ForgeLayout.tilePadding)
    }

    private var repsBlock: some View {
        LoggerStepper(
            title: "REPS PERFORMED",
            spokenName: "Reps",
            value: proposedReps,
            onMinus: { if proposedReps > 1 { proposedReps -= 1 } },
            onPlus: { proposedReps += 1 }
        )
        .forgeWell(padding: ForgeLayout.tilePadding)
    }

    private var weightBlock: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            LoggerStepper(
                title: "WEIGHT (\(TrainingWeight.unit(units).uppercased()))",
                spokenName: "Weight in \(TrainingWeight.spokenUnit(units))",
                value: proposedWeight,
                display: TrainingWeight.value(proposedWeight, units),
                onMinus: { proposedWeight = TrainingWeight.adjusted(proposedWeight, by: -TrainingWeight.fineStep(units), units) },
                onPlus: { proposedWeight = TrainingWeight.adjusted(proposedWeight, by: TrainingWeight.fineStep(units), units) }
            )
            ForgeEqualColumnsLayout(columns: 4, spacing: FDS.Spacing.sm) {
                ForEach(TrainingWeight.jumps(units), id: \.self) { jump in
                    let text = jump == jump.rounded() ? "\(Int(abs(jump)))" : String(format: "%.1f", abs(jump))
                    ForgeChipButton(
                        label: jump > 0 ? "+\(text)" : "−\(text)",
                        energy: .ember,
                        fillsWidth: true
                    ) {
                        proposedWeight = TrainingWeight.adjusted(proposedWeight, by: jump, units)
                    }
                    .accessibilityLabel("\(jump > 0 ? "Add" : "Remove") \(text) \(TrainingWeight.spokenUnit(units))")
                }
            }
        }
        .forgeWell(padding: ForgeLayout.tilePadding)
    }

    private var effortBlock: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeCardHeader(title: "EFFORT") {
                Text("RPE \(proposedRPE) — \(rpeLabel(proposedRPE))")
                    .font(HomeType.label)
                    .monospacedDigit()
                    .foregroundStyle(rpeColor(proposedRPE))
                    .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
            }
            ForgeEqualColumnsLayout(columns: 5, spacing: FDS.Spacing.sm) {
                ForEach(1...10, id: \.self) { level in
                    ForgeScaleCell(
                        title: "\(level)",
                        selected: level == proposedRPE,
                        tint: rpeColor(level),
                        accessibilityLabel: "RPE \(level), \(rpeLabel(level))"
                    ) {
                        proposedRPE = level
                    }
                }
            }
        }
    }

    private var confirmTitle: String {
        if exercise.weight != nil, proposedWeight > 0 {
            return "Log \(TrainingWeight.label(proposedWeight, units)) × \(proposedReps)"
        }
        return "Log \(proposedReps) reps"
    }

    var body: some View {
        WorkoutBottomPanel(onCancel: onCancel) {
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                headerRow
                rationaleRow
                repsBlock
                if exercise.weight != nil {
                    weightBlock
                }
                effortBlock
            }
        } footer: {
            ForgePrimaryButton(title: confirmTitle, icon: "checkmark.circle.fill", accent: .ember, action: onConfirm)
        }
    }
}

/// Big value with 44 pt minus and plus buttons. The value is also an
/// adjustable element, so VoiceOver can swipe up and down.
private struct LoggerStepper: View {
    let title: String
    let spokenName: String
    let value: Int
    /// What to show and speak; defaults to the raw value.
    var display: String? = nil
    let onMinus: () -> Void
    let onPlus: () -> Void

    @ScaledMetric(relativeTo: .largeTitle) private var numeralSize: CGFloat = 52

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            Text(title)
                .forgeSectionLabel(tint: .textTertiary)
                .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconButton(
                    systemImage: "minus",
                    accent: .ember,
                    accessibilityLabel: "Decrease \(spokenName.lowercased())",
                    tinted: false,
                    action: onMinus
                )
                Text(display ?? "\(value)")
                    .font(ForgeFont.sans(ForgeLayout.scaledCap(numeralSize, base: 52), weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(spokenName)
                    .accessibilityValue(display ?? "\(value)")
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: onPlus()
                        case .decrement: onMinus()
                        @unknown default: break
                        }
                    }
                ForgeIconButton(
                    systemImage: "plus",
                    accent: .ember,
                    accessibilityLabel: "Increase \(spokenName.lowercased())",
                    action: onPlus
                )
            }
        }
    }
}

// MARK: - Pain logger

struct PainLoggerPanel: View {
    let exerciseName: String
    let onLog:    (PainEntry) -> Void
    let onCancel: () -> Void
    @State private var selectedLocation = "Knee"
    @State private var severity = 5
    private let locations = ["Shoulder", "Elbow", "Wrist", "Lower Back", "Hip", "Knee", "Ankle", "Neck", "Other"]

    private var severityTone: Color { severity >= 7 ? ForgeProgressChrome.miss : Color.amber }

    private var severityNote: String {
        if severity >= 7 { return "Sharp pain — ARIA will pull you off this movement." }
        if severity >= 5 { return "ARIA may swap to a joint-friendly variant." }
        return "Logged for ARIA to monitor."
    }

    private var headerRow: some View {
        HStack(spacing: ForgeLayout.rowGap) {
            ForgeIconWell(systemImage: "exclamationmark.triangle.fill", tint: .amber)
            VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                Text("LOG PAIN / DISCOMFORT")
                    .forgeSectionLabel(tint: .textTertiary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text(exerciseName)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ForgeIconButton(
                systemImage: "xmark",
                accent: .textSecondary,
                accessibilityLabel: "Cancel pain logging",
                tinted: false,
                action: onCancel
            )
        }
    }

    private var locationBlock: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            Text("LOCATION")
                .forgeSectionLabel(tint: .textTertiary)
                .accessibilityAddTraits(.isHeader)
            ForgeFlowLayout(lineSpacing: ForgeLayout.interactiveChipLineGap) {
                ForEach(locations, id: \.self) { loc in
                    ForgeChipButton(label: loc, energy: .amber, selected: selectedLocation == loc) {
                        selectedLocation = loc
                    }
                }
            }
        }
    }

    private var severityBlock: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeCardHeader(title: "SEVERITY") {
                Text("\(severity)/10")
                    .font(HomeType.label)
                    .monospacedDigit()
                    .foregroundStyle(severityTone)
                    .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
            }
            ForgeEqualColumnsLayout(columns: 5, spacing: FDS.Spacing.sm) {
                ForEach(1...10, id: \.self) { level in
                    let cellTint: Color = level >= 7 ? ForgeProgressChrome.miss : .amber
                    ForgeScaleCell(
                        title: "\(level)",
                        selected: level == severity,
                        tint: cellTint,
                        accessibilityLabel: "Severity \(level) out of 10"
                    ) {
                        severity = level
                    }
                }
            }
            Text(severityNote)
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
        }
    }

    var body: some View {
        WorkoutBottomPanel(onCancel: onCancel) {
            VStack(alignment: .leading, spacing: ForgeLayout.groupBreak) {
                headerRow
                locationBlock
                severityBlock
            }
        } footer: {
            ForgePrimaryButton(title: "Log Pain", icon: "plus.circle.fill", accent: .ember) {
                onLog(PainEntry(location: selectedLocation, severity: severity, exerciseName: exerciseName))
            }
        }
    }
}

// MARK: - PR banner

struct PRBannerView: View {
    let exerciseName: String

    private var card: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Personal record", tint: .ember)
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: "trophy.fill", tint: .ember)
                Text(exerciseName)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
        }
        .forgeContentCard(accent: .ember)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Personal record, \(exerciseName)")
    }

    var body: some View {
        VStack(spacing: 0) {
            card
                .padding(.horizontal, ForgeLayout.screenInset)
                .padding(.top, FDS.Spacing.sm)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Rest

struct RestTimerView: View {
    let restTimeLeft: Int
    let totalRest:    Int
    let nextLabel:    String
    var nextDetail:   String? = nil
    let onSkip:       () -> Void
    /// Optional nudge (-15 / +15 seconds). When nil only Skip is offered.
    var onAdjust:     ((Int) -> Void)? = nil

    @ScaledMetric(relativeTo: .largeTitle) private var restRingSize: CGFloat = 200
    @ScaledMetric(relativeTo: .largeTitle) private var restNumeralSize: CGFloat = 56
    @Environment(\.dynamicTypeSize) private var typeSize

    private var percent: Int {
        guard totalRest > 0 else { return 0 }
        let fraction = Double(restTimeLeft) / Double(totalRest)
        return Int((fraction * 100).rounded())
    }
    private var getReady: Bool { restTimeLeft > 0 && restTimeLeft <= 3 }
    private var restDone: Bool { totalRest > 0 && restTimeLeft == 0 }
    private var ringEnergy: Color { getReady ? Color.ember : ForgeProgressChrome.miss }

    private var ringCenter: some View {
        VStack(spacing: ForgeLayout.labelValueGap) {
            Text("\(restTimeLeft)")
                .font(ForgeFont.sans(ForgeLayout.scaledCap(restNumeralSize, base: 56), weight: .bold))
                .monospacedDigit()
                .foregroundStyle(getReady ? Color.ember : Color.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            Text(getReady ? "Get ready" : "sec")
                .font(HomeType.micro)
                .foregroundStyle(getReady ? Color.ember : Color.textTertiary)
                .forgeGlanceText()
        }
        .padding(.horizontal, ForgeLayout.cardPadding)
    }

    private var ring: some View {
        ForgeProgressRing(
            progress: percent,
            energy: ringEnergy,
            size: ForgeLayout.scaledCap(restRingSize, base: 200),
            eventGlow: restDone
        ) {
            ringCenter
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rest timer")
        .accessibilityValue("\(restTimeLeft) seconds remaining")
        .accessibilityAddTraits(.updatesFrequently)
    }

    @ViewBuilder
    private var controlButtons: some View {
        if let onAdjust {
            ForgeSecondaryButton(title: "−15s", accent: ForgeProgressChrome.emberSteel) { onAdjust(-15) }
                .accessibilityLabel("Subtract 15 seconds rest")
            ForgeSecondaryButton(title: "Skip", icon: "forward.fill", accent: ForgeProgressChrome.emberSteel, action: onSkip)
            ForgeSecondaryButton(title: "+15s", accent: ForgeProgressChrome.emberSteel) { onAdjust(15) }
                .accessibilityLabel("Add 15 seconds rest")
        } else {
            ForgeSecondaryButton(title: "Skip Rest", icon: "forward.fill", accent: ForgeProgressChrome.emberSteel, action: onSkip)
        }
    }

    @ViewBuilder
    private var controls: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: ForgeLayout.tileGap) { controlButtons }
        } else if onAdjust != nil {
            ForgeEqualColumnsLayout(columns: 3, spacing: ForgeLayout.tileGap) { controlButtons }
        } else {
            controlButtons
        }
    }

    private var upNext: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Up next")
            ForgeListRow(
                icon: "figure.strengthtraining.traditional",
                iconColor: .steel,
                title: nextLabel,
                subtitle: nextDetail
            )
        }
        .forgeContentCard(tint: .steel)
    }

    var body: some View {
        VStack(spacing: ForgeLayout.heroGap) {
            Text("REST")
                .forgeSectionLabel(tint: .textTertiary)
                .accessibilityAddTraits(.isHeader)
            ring
            controls
            upNext
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, ForgeLayout.screenInset)
        .padding(.top, ForgeLayout.screenTop)
        .padding(.bottom, ForgeLayout.sectionGap)
    }
}
