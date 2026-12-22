import SwiftUI
import ForgeCore

// ============================================================
// MARK: - Home widget board
// ============================================================

/// The cards a user can pin on Forge Home. Separate from the iOS Home
/// Screen widgets, but they show the same numbers so pinning one here
/// and adding the matching widget outside the app never disagree.
struct HomeWidgetBoard: View {
    @EnvironmentObject var store: AppStore
    @State private var pins: [HomePinnedWidgetKind] = HomeWidgetBoardStore.load()
    @State private var editing = false

    /// A missing save stays empty. `.preview` is the widget gallery sample
    /// (7.4 h, 1.42 L) and must not appear as this person's day.
    private var snapshot: HomeWidgetSnapshot? {
        HomeWidgetSnapshotStore.load()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.md) {
            ForgeCardHeader(title: "WIDGETS") {
                if !HomeWidgetBoardStore.availableToAdd(from: pins).isEmpty {
                    Menu {
                        ForEach(HomeWidgetBoardStore.availableToAdd(from: pins)) { kind in
                            Button {
                                HomeWidgetBoardStore.add(kind)
                                pins = HomeWidgetBoardStore.load()
                                ForgeHaptics.play(.press)
                            } label: {
                                Label(kind.title, systemImage: kind.systemImage)
                            }
                        }
                    } label: {
                        Label("Add", systemImage: "plus")
                            .font(FDS.TypeScale.Dynamic.caption)
                            .foregroundStyle(Color.ember)
                    }
                    .accessibilityLabel("Add a widget to Home")
                }
                if !pins.isEmpty {
                    Button(editing ? "Done" : "Edit") {
                        withForgeMotion(ForgeMotion.smooth) { editing.toggle() }
                    }
                    .font(FDS.TypeScale.Dynamic.caption)
                    .foregroundStyle(Color.textSecondary)
                    .forgeTapOutset(vertical: 14, horizontal: 8)
                    .accessibilityLabel(editing ? "Done editing widgets" : "Edit widgets")
                }
            }

            if pins.isEmpty {
                empty
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: FDS.Spacing.sm), GridItem(.flexible(), spacing: FDS.Spacing.sm)], spacing: FDS.Spacing.sm) {
                    ForEach(pins) { kind in
                        HomePinnedWidgetCard(kind: kind, snapshot: snapshot, editing: editing) {
                            HomeWidgetBoardStore.remove(kind)
                            pins = HomeWidgetBoardStore.load()
                            ForgeHaptics.play(.press)
                            if pins.isEmpty { editing = false }
                        }
                    }
                }
            }
        }
        .onAppear { pins = HomeWidgetBoardStore.load() }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
            Text("Nothing pinned yet")
                .font(ForgeType.bodyStrong)
                .foregroundColor(.textPrimary)
            Text("Tap Add to pin Hydration, Sleep, Cycle, Workout or Lifestyle here. The same cards work as iPhone Home Screen widgets.")
                .font(ForgeFont.sans(12, relativeTo: .caption))
                .foregroundColor(.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeContentCard()
    }
}

private struct HomePinnedWidgetCard: View {
    @EnvironmentObject var store: AppStore
    let kind: HomePinnedWidgetKind
    let snapshot: HomeWidgetSnapshot?
    let editing: Bool
    let onRemove: () -> Void

    private var lines: HomePinnedWidgetLines { kind.boardLines(from: snapshot) }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
                HStack(spacing: FDS.Spacing.xs) {
                    ZStack {
                        Circle()
                            .fill(accent.opacity(0.18))
                            .frame(width: 24, height: 24)
                        Image(systemName: kind.systemImage)
                            .font(.system(size: FDS.Icon.xs, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    Text(kind.title.uppercased())
                        .font(FDS.TypeScale.Dynamic.micro)
                        .tracking(0.5)
                        .foregroundColor(.textTertiary)
                    Spacer(minLength: 0)
                    if !editing {
                        Image(systemName: "chevron.right")
                            .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                            .foregroundStyle(Color.textTertiary)
                            .accessibilityHidden(true)
                    }
                }
                content
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .forgeContentCard(tint: accent, padding: FDS.Spacing.md)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(kind.title). \(lines.primary). \(lines.secondary)")
        .accessibilityHint(editing ? "" : "Opens \(kind.title)")
        .accessibilityRemoveTraits(editing ? .isButton : [])
        .overlay(alignment: .topTrailing) {
            if editing {
                Button(action: onRemove) {
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: FDS.Icon.lg, weight: .semibold))
                        .foregroundStyle(Color.alert)
                        .frame(width: ForgeUX.minTap, height: ForgeUX.minTap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(kind.title) from Home")
                .forgeTransition(.opacity)
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
            Text(lines.primary)
                .font(kind == .workout ? ForgeType.bodyStrong : FDS.TypeScale.Dynamic.metric)
                .foregroundColor(.textPrimary)
                .lineLimit(kind == .workout ? 2 : 1)
                .minimumScaleFactor(ForgeLayout.labelMinScale)
            Text(lines.secondary)
                .font(ForgeFont.sans(11, relativeTo: .caption2))
                .foregroundColor(.textSecondary)
                .lineLimit(2)
        }
    }

    private var accent: Color {
        switch kind {
        case .hydration: return Color.steel
        case .sleep:     return .aurora
        case .cycle:     return Color(hex: "EC4899")
        case .workout:   return .ember
        case .lifestyle: return .vitality
        }
    }

    private func open() {
        guard !editing else { return }
        switch kind {
        case .hydration: store.openHydration()
        case .sleep:     store.navigation.activeTab = .sleep
        case .cycle:     store.openCycleHealth(pane: "me")
        case .workout:   store.navigation.activeTab = .workout
        case .lifestyle: store.navigation.activeTab = .lifestyle
        }
    }

}
