import SwiftUI
import ForgeCore

// MARK: - CycleGlanceCard
//
// A read-only glance at the cycle phase the iPhone already syncs into the
// shared snapshot. The fields have been in WatchSnapshot the whole time,
// written by MenstrualHealthStore.recompute(), and nothing on the watch read
// them.
//
// Deliberately read-only, and deliberately not on the default Home scroll for
// anyone without cycle data. This is the most sensitive category Forge holds:
// a wrist is glanced at by other people, and the iOS app has a whole redaction
// boundary around what a supporter may see. Adding *logging* here would mean
// reproducing that boundary on the watch, which is its own change with its own
// review — not something to slip into a batch of features.
//
// So: it shows a phase and a day count when the phone has synced them, and
// nothing at all otherwise.

struct CycleGlanceCard: View {
    let snapshot: WatchSnapshot?
    @State private var bleedLogged = false

    private var surface: CycleSurfacePolicy.Presentation {
        CycleSurfacePolicy.presentation(
            discretion: snapshot?.cycleDiscretion,
            phase: snapshot?.cyclePhase,
            daysUntilPeriod: snapshot?.cycleNextPeriodDaysAway,
            lifeStage: snapshot?.cycleLifeStage,
            lockSafeLine: snapshot?.cycleLockSafeLine
        )
    }

    private var phase: String? {
        let hasCycle = snapshot?.cycleDiscretion != nil
            || snapshot?.cyclePhase != nil
            || snapshot?.cycleLifeStage != nil
            || snapshot?.cycleLockSafeLine != nil
        guard hasCycle, surface.showsDetail, !surface.title.isEmpty else { return nil }
        return surface.title
    }

    var body: some View {
        if let phase {
            VStack(alignment: .leading, spacing: 4) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: ForgeDS.Spacing.sm) {
                        Image(systemName: "circle.hexagonpath.fill")
                            .font(.system(size: ForgeDS.Icon.xs))
                            .foregroundStyle(ForgePalette.aurora)
                        Text(phase)
                            .font(ForgeFont.sans(12.5, weight: .semibold))
                            .foregroundStyle(ForgePalette.textPrimary)
                        Spacer(minLength: 0)
                        if surface.showsDayCount, let day = snapshot?.cycleDayInCycle {
                            Text("Day \(day)")
                                .font(ForgeFont.sans(11))
                                .foregroundStyle(ForgePalette.textSecondary)
                        }
                    }
                    if let line = supportingLine {
                        Text(line)
                            .font(ForgeFont.sans(10.5))
                            .foregroundStyle(ForgePalette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    // The phone owns the sync; this card only ever displays what it
                    // was last handed. Saying when makes that dependency visible
                    // instead of implying the watch itself just checked.
                    if let updated = snapshot?.updatedAt {
                        Label("Synced \(updated.formatted(.relative(presentation: .named)))", systemImage: "arrow.triangle.2.circlepath")
                            .font(ForgeFont.sans(9.5))
                            .foregroundStyle(ForgePalette.textTertiary)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityText)

                if CycleSurfacePolicy.allowsBleedMark(discretion: snapshot?.cycleDiscretion) {
                    HapticButton(haptic: .click) {
                        WatchSnapshotStore.update(reloadWidgets: false) { snapshot in
                            snapshot.pendingBleedFlow = "medium"
                            snapshot.pendingBleedDayKey = CycleDayStamp.key()
                        }
                        bleedLogged = true
                    } label: {
                        Label(
                            bleedLogged ? "Noted — syncs to iPhone" : CycleHandoffCopy.watchBleed,
                            systemImage: bleedLogged ? "checkmark.circle.fill" : "plus.circle"
                        )
                        .font(ForgeType.Compact.micro)
                        .foregroundStyle(bleedLogged ? ForgePalette.success : ForgePalette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                    .tint(bleedLogged ? ForgePalette.success : ForgePalette.aurora)
                    .disabled(bleedLogged)
                }
            }
            .padding(ForgeDS.Spacing.md)
            .background(
                RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                    .fill(ForgePalette.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                            .stroke(ForgePalette.border, lineWidth: 0.5)
                    )
            )
        }
    }

    /// Days-until framed as information, never as a countdown to dread, and
    /// only when the estimate is close enough to be worth stating. Forge's
    /// estimate is an estimate; saying "18 days" implies a precision it does
    /// not have.
    private var supportingLine: String? {
        surface.detail
    }

    private var accessibilityText: String {
        CycleSurfacePolicy.glanceAccessibility(
            discretion: snapshot?.cycleDiscretion,
            title: phase ?? "",
            showsDayCount: surface.showsDayCount,
            day: snapshot?.cycleDayInCycle,
            detail: supportingLine
        )
    }
}
