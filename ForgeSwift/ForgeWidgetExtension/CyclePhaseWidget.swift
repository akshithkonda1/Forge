import WidgetKit
import SwiftUI
import ForgeCore

// MARK: - CyclePhaseWidget
//
// Lockscreen widget (accessoryCircular + accessoryRectangular) showing the
// user's current cycle phase and day. Data comes from the shared App Group
// WatchSnapshot — same path as Watch complications, updated every recompute().

struct CyclePhaseEntry: TimelineEntry {
    let date: Date
    let snapshot: WatchSnapshot?
}

struct CyclePhaseProvider: TimelineProvider {
    func placeholder(in context: Context) -> CyclePhaseEntry {
        CyclePhaseEntry(date: Date(), snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (CyclePhaseEntry) -> Void) {
        completion(CyclePhaseEntry(date: Date(), snapshot: WatchSnapshotStore.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CyclePhaseEntry>) -> Void) {
        let entry = CyclePhaseEntry(date: Date(), snapshot: WatchSnapshotStore.load())
        let refresh = Calendar.current.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
        completion(Timeline(entries: [entry], policy: .after(refresh)))
    }
}

struct CyclePhaseWidgetView: View {
    let entry: CyclePhaseEntry
    @Environment(\.widgetFamily) var family

    private var mode: CycleDiscretionMode {
        CycleDiscretionMode(rawValue: CycleSurfacePolicy.discretion(raw: entry.snapshot?.cycleDiscretion)) ?? .kind
    }

    private var phaseIcon: String {
        CycleSurfacePolicy.phaseIcon(entry.snapshot?.cyclePhase)
    }

    private var phaseLabel: String {
        CycleSurfacePolicy.presentation(
            discretion: "clinical",
            phase: entry.snapshot?.cyclePhase,
            daysUntilPeriod: nil,
            lifeStage: entry.snapshot?.cycleLifeStage,
            lockSafeLine: nil
        ).title
    }

    var body: some View {
        switch mode {
        case .stealth:
            stealth
        case .kind:
            kind
        case .clinical:
            clinical
        }
    }

    private var stealth: some View {
        Image(systemName: "lock.fill")
            .foregroundStyle(.secondary)
            .accessibilityLabel(CycleSurfacePolicy.concealedAccessibilityLabel)
    }

    private var kind: some View {
        let line = entry.snapshot?.cycleLockSafeLine ?? "Take it easy"
        return Group {
            switch family {
            case .accessoryCircular:
                VStack(spacing: ForgeDS.Spacing.xxs) {
                    Image(systemName: "heart.fill")
                        .font(.caption)
                    Text("Easy")
                        .font(ForgeFont.sans(.caption2))
                }
            case .accessoryRectangular:
                Label(line, systemImage: "heart.fill")
                    .font(ForgeFont.sans(.caption))
            default:
                VStack(alignment: .leading, spacing: ForgeDS.Spacing.sm) {
                    Text("Today")
                        .font(ForgeFont.sans(10, weight: .bold))
                        .tracking(0.6)
                    Text(line)
                        .font(ForgeFont.sans(.headline, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .padding(ForgeDS.Spacing.lg)
            }
        }
        .accessibilityLabel(line)
    }

    /// Phase and day are the one cycle detail a stranger could read off a
    /// locked phone, so they're privacy-sensitive: iOS hides them while
    /// locked. VoiceOver reads one line instead of the phase symbol's name.
    private var clinical: some View {
        clinicalContent
            .privacySensitive()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(clinicalSpoken)
    }

    private var clinicalSpoken: String {
        guard let snap = entry.snapshot, snap.cyclePhase != nil else { return "Cycle, nothing to show yet" }
        if let day = snap.cycleDayInCycle { return "Cycle, \(phaseLabel), day \(day)" }
        return "Cycle, \(phaseLabel)"
    }

    @ViewBuilder
    private var clinicalContent: some View {
        if let snap = entry.snapshot, snap.cyclePhase != nil {
            switch family {
            case .accessoryCircular:
                VStack(spacing: ForgeDS.Spacing.xxs) {
                    Image(systemName: phaseIcon)
                        .font(.title3)
                        .foregroundStyle(ForgePalette.ember)
                    if let day = snap.cycleDayInCycle {
                        Text("Day \(day)")
                            .font(ForgeFont.sans(.caption2))
                            .monospacedDigit()
                    }
                }
            case .accessoryRectangular:
                HStack(spacing: 6) {
                    Image(systemName: phaseIcon)
                        .foregroundStyle(ForgePalette.ember)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(phaseLabel)
                            .font(ForgeFont.sans(.caption)).fontWeight(.semibold)
                        if let day = snap.cycleDayInCycle {
                            Text("Day \(day)")
                                .font(ForgeFont.sans(.caption2))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            default:
                VStack(alignment: .leading, spacing: ForgeDS.Spacing.sm) {
                    WidgetChrome.eyebrow("Cycle", color: ForgePalette.ember, showNest: false)
                    ZStack {
                        Circle()
                            .fill(ForgePalette.ember.opacity(0.16))
                            .frame(width: 34, height: 34)
                        Image(systemName: phaseIcon)
                            .font(.system(size: ForgeDS.Icon.md, weight: .semibold))
                            .foregroundStyle(ForgePalette.ember)
                    }
                    Text(phaseLabel)
                        .font(ForgeFont.sans(.headline, weight: .semibold))
                        .foregroundStyle(ForgePalette.textPrimary)
                    if let day = snap.cycleDayInCycle {
                        Text("Day \(day)")
                            .font(ForgeFont.sans(.caption))
                            .monospacedDigit()
                            .foregroundStyle(ForgePalette.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(ForgeDS.Spacing.lg)
            }
        } else {
            Image(systemName: "circle.dashed")
                .foregroundStyle(.secondary)
        }
    }
}

struct CyclePhaseWidget: Widget {
    let kind = "CyclePhaseWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: CyclePhaseProvider()) { entry in
            CyclePhaseWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(ForgeWidgetLink.cycle)
        }
        .configurationDisplayName("Cycle Phase")
        .description("Cycle glance. Discretion Mode in Settings controls whether phase is visible.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}
