import SwiftUI
import ForgeCore

/// A small, faithful, non-interactive miniature of the page a tour chapter
/// is about. Built from Forge tokens and sample data — not a screenshot.
/// The key area of that page is outlined so the one idea is easy to find.
struct ForgeTourPagePreview: View {
    let beat: ForgeTutorial.Beat

    var body: some View {
        preview
            .padding(FDS.Spacing.sm)
            .frame(maxWidth: .infinity)
            .frame(height: 132)
            .background(
                RoundedRectangle(cornerRadius: FDS.Radius.lg, style: .continuous)
                    .fill(Color.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: FDS.Radius.lg, style: .continuous)
                    .strokeBorder(Color.borderHairline, lineWidth: ForgeUX.hairline)
            )
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLine)
            .accessibilityAddTraits(.isImage)
    }

    private var accessibilityLine: String {
        "Sample of the \(beat.title) page. Highlighted: \(beat.previewHighlight)."
    }

    @ViewBuilder
    private var preview: some View {
        switch beat.preview {
        case .welcome: welcomePreview
        case .home: homePreview
        case .sleep: sleepPreview
        case .train: trainPreview
        case .progress: progressPreview
        case .lifestyle: lifestylePreview
        case .hydration: hydrationPreview
        case .cycle: cyclePreview
        case .aria: ariaPreview
        case .you: youPreview
        case .watch: watchPreview
        case .none: EmptyView()
        }
    }

    private var welcomePreview: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            Text("TODAY")
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
            HStack(spacing: FDS.Spacing.sm) {
                tessera("Sleep", lit: true)
                tessera("Train", lit: true)
                tessera("Water", lit: false)
                tessera("Move", lit: true)
            }
            .padding(FDS.Spacing.xs)
            .overlay(highlightStroke)
        }
    }

    private var homePreview: some View {
        HStack(spacing: FDS.Spacing.md) {
            ZStack {
                Circle()
                    .stroke(Color.trackFill, lineWidth: 6)
                Circle()
                    .trim(from: 0, to: 0.72)
                    .stroke(Color.steel, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("72")
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .monospacedDigit()
            }
            .frame(width: 64, height: 64)
            .padding(FDS.Spacing.xs)
            .overlay(highlightStroke)

            VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
                Text("Good")
                    .font(HomeType.status)
                    .foregroundStyle(Color.steel)
                Text("The ring is the day.")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                Capsule()
                    .fill(Color.steel)
                    .frame(width: 72, height: 10)
            }
            Spacer(minLength: 0)
        }
    }

    private var sleepPreview: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            Text("LAST NIGHT")
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
            HStack(alignment: .firstTextBaseline, spacing: FDS.Spacing.sm) {
                Text("7h 12m")
                    .font(HomeType.sessionTitle)
                    .foregroundStyle(Color.textPrimary)
                    .monospacedDigit()
                Text("asleep")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(.horizontal, FDS.Spacing.xs)
            .overlay(highlightStroke)
            GeometryReader { geo in
                HStack(spacing: 2) {
                    stageBar(Color.steel, width: geo.size.width * 0.22)
                    stageBar(Color.aurora, width: geo.size.width * 0.20)
                    stageBar(SleepPalette.lightStage, width: geo.size.width * 0.48)
                    stageBar(ForgeProgressChrome.miss, width: geo.size.width * 0.10)
                }
            }
            .frame(height: 10)
            Text("11:10 PM  →  6:42 AM")
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .monospacedDigit()
        }
    }

    private var trainPreview: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            Text("TODAY")
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
            VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
                Text("Lower Body Strength")
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                Text("48 min · Moderate")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(FDS.Spacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.wellFill)
            .overlay(highlightStroke)
        }
    }

    private var progressPreview: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            Text("THIS WEEK")
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
            HStack(spacing: FDS.Spacing.xs) {
                ForEach(0..<7, id: \.self) { index in
                    RoundedRectangle(cornerRadius: FDS.Radius.xs, style: .continuous)
                        .fill(index == 5 ? Color.trackFill : Color.steel.opacity(0.55))
                        .frame(height: 28)
                }
            }
            .padding(FDS.Spacing.xs)
            .overlay(highlightStroke)
        }
    }

    private var lifestylePreview: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            Text("HABITS")
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
            VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
                habitRow("Walk after lunch", done: true)
                habitRow("Water with meals", done: true)
                habitRow("Lights out on time", done: false)
            }
            .padding(FDS.Spacing.xs)
            .overlay(highlightStroke)
        }
    }

    private var hydrationPreview: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            Text("WATER")
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
            HStack(spacing: FDS.Spacing.xs) {
                ForEach(0..<8, id: \.self) { index in
                    Capsule()
                        .fill(index < 5 ? Color.steel : Color.trackFill)
                        .frame(width: 10, height: 28)
                }
            }
            .padding(FDS.Spacing.xs)
            .overlay(highlightStroke)
            Text("5 of 8 glasses")
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
        }
    }

    private var cyclePreview: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            Text("CYCLE")
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
            HStack(spacing: FDS.Spacing.sm) {
                Image(systemName: "lock.fill")
                    .forgeIconFont(FDS.Icon.sm, weight: .semibold)
                    .foregroundStyle(Color.steel)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Private on this phone")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                    Text("Day 12")
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(FDS.Spacing.sm)
            .background(Color.wellFill)
            .overlay(highlightStroke)
        }
    }

    private var ariaPreview: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            HStack(spacing: FDS.Spacing.sm) {
                ARIAIdentityMark(state: .idle, mood: .energized, size: 18, amplitude: 0.2, showsPresence: true)
                    .accessibilityHidden(true)
                Text("Ask when you want a coach.")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textSecondary)
            }
            HStack {
                Text("Ask ARIA")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                Spacer(minLength: 0)
            }
            .padding(FDS.Spacing.sm)
            .background(Color.wellFill)
            .overlay(highlightStroke)
        }
    }

    private var youPreview: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            youRow("Profile")
            youRow("Settings")
            youRow("ARIA's memory")
                .overlay(highlightStroke)
        }
    }

    private var watchPreview: some View {
        HStack(spacing: FDS.Spacing.sm) {
            watchTile("Sleep", "7.2h")
            watchTile("Water", "5")
            watchTile("Train", "Today")
        }
        .padding(FDS.Spacing.xs)
        .overlay(highlightStroke)
    }

    private var highlightStroke: some View {
        RoundedRectangle(cornerRadius: FDS.Radius.sm, style: .continuous)
            .strokeBorder(Color.steel.opacity(0.7), lineWidth: ForgeUX.hairline)
    }

    private func tessera(_ title: String, lit: Bool) -> some View {
        VStack(spacing: 4) {
            RoundedRectangle(cornerRadius: FDS.Radius.sm, style: .continuous)
                .fill(lit ? Color.steel.opacity(0.7) : Color.trackFill)
                .frame(height: 28)
            Text(title)
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
        }
        .frame(maxWidth: .infinity)
    }

    private func stageBar(_ color: Color, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: FDS.Radius.xs, style: .continuous)
            .fill(color)
            .frame(width: max(4, width - 2), height: 10)
    }

    private func habitRow(_ title: String, done: Bool) -> some View {
        HStack(spacing: FDS.Spacing.sm) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .forgeIconFont(FDS.Icon.sm, weight: .semibold)
                .foregroundStyle(done ? Color.vitality : Color.textTertiary)
            Text(title)
                .font(HomeType.micro)
                .foregroundStyle(Color.textPrimary)
            Spacer(minLength: 0)
        }
    }

    private func youRow(_ title: String) -> some View {
        HStack {
            Text(title)
                .font(HomeType.micro)
                .foregroundStyle(Color.textPrimary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, FDS.Spacing.sm)
        .padding(.vertical, FDS.Spacing.xs)
        .background(Color.wellFill)
    }

    private func watchTile(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
            Text(value)
                .font(HomeType.status)
                .foregroundStyle(Color.textPrimary)
        }
        .padding(FDS.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.wellFill)
    }
}
