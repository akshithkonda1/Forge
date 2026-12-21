import SwiftUI
import ForgeCore

/// Primary entry into Cycle Health. Not a bottom tab — the shell presents the page.
struct HomeCycleModule: View {
    @ObservedObject private var cycleStore = MenstrualHealthStore.shared
    @EnvironmentObject private var store: AppStore
    var onOpen: () -> Void

    /// Same rule `CycleHealthLaunch` uses so the tile and the opened pane match.
    private var preferPartner: Bool {
        !cycleStore.settings.enabled
            && store.profile.userProfile.gender != .female
            && store.profile.userProfile.biologicalSex?.cycleAutoEnabled != true
    }

    private var phase: MenstrualPhase {
        if stealthHome { return .unknown }
        if preferPartner || (!cycleStore.consentedPeople.isEmpty && !cycleStore.settings.enabled) {
            if let person = cycleStore.mostTimelyPerson,
               let snap = cycleStore.personSnapshots[person.id] {
                return snap.phase
            }
            return cycleStore.partnerSnapshot.phase
        }
        return cycleStore.snapshot.phase
    }

    private var accent: Color { Color(hex: phase.accentHex) }

    private var stealthHome: Bool {
        cycleStore.settings.enabled && cycleStore.settings.discretionMode == .stealth
    }

    private var kindHome: Bool {
        cycleStore.settings.enabled && cycleStore.settings.discretionMode == .kind
    }

    private var title: String {
        if stealthHome { return "Forge" }
        if kindHome { return CycleDiscretionMode.kind.lockSafeLine }
        if cycleStore.settings.enabled, let day = cycleStore.snapshot.dayInCycle {
            return "\(cycleStore.snapshot.phase.label) · Day \(day)"
        }
        if cycleStore.consentedPeople.count > 1 {
            return "Supporting \(ForgePlural.count(cycleStore.consentedPeople.count, "person", plural: "people"))"
        }
        if let person = cycleStore.selectedPerson ?? cycleStore.consentedPeople.first,
           person.settings.enabled, person.settings.consentAcknowledged {
            let name = person.displayName
            if let day = (cycleStore.personSnapshots[person.id] ?? cycleStore.partnerSnapshot).dayInCycle {
                return "\(name) · Day \(day)"
            }
            return "Supporting \(name)"
        }
        return "Cycle Health"
    }

    private var subtitle: String {
        if stealthHome {
            return CyclePrivacy.shortPromise
        }
        if kindHome {
            return "Open when you want the details."
        }
        if cycleStore.settings.enabled {
            return cycleStore.snapshot.trainingNote
        }
        if !cycleStore.consentedPeople.isEmpty {
            if cycleStore.consentedPeople.count > 1 {
                return cycleStore.consentedPeople.map { $0.role.shortLabel }.joined(separator: " · ")
            }
            return "Family support · open to log or ask ARIA"
        }
        return "Private by design — invite from Support, or opt into My cycle anytime"
    }

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: FDS.Spacing.md) {
                HStack {
                    Text(stealthHome || kindHome ? "Today" : "Cycle")
                        .forgeSectionLabel()
                    Spacer()
                    Text("Open")
                        .font(FDS.TypeScale.Dynamic.caption)
                        .foregroundStyle(accent)
                }

                HStack(spacing: FDS.Spacing.md) {
                    ZStack {
                        Circle()
                            .stroke(accent.opacity(0.22), lineWidth: 6)
                            .frame(width: 56, height: 56)
                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(accent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                            .frame(width: 56, height: 56)
                            .rotationEffect(.degrees(-90))
                        Image(systemName: phase.icon)
                            .font(.system(size: FDS.Icon.lg, weight: .semibold))
                            .foregroundStyle(accent)
                    }

                    VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
                        Text(title)
                            .font(FDS.TypeScale.Dynamic.title)
                            .foregroundColor(.textPrimary)
                            .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                        Text(subtitle)
                            .font(FDS.TypeScale.Dynamic.caption)
                            .foregroundColor(.textTertiary)
                            // Discreet mode shows the full privacy line, departure-copy exception included.
                            .lineLimit(4)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.system(size: FDS.Icon.sm, weight: .semibold))
                        .foregroundColor(.textTertiary)
                }

                // Facts only. Privacy is the lock line below, so no "Private" chip.
                let chips = factChips
                if !chips.isEmpty {
                    HStack(spacing: FDS.Spacing.sm) {
                        ForEach(chips.indices, id: \.self) { i in
                            miniChip(chips[i].text, chips[i].color)
                        }
                        Spacer(minLength: 0)
                    }
                }

                HStack(spacing: FDS.Spacing.xs) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                        .foregroundStyle(Color.vitality)
                    Text(CyclePrivacy.shortPromise)
                        .font(FDS.TypeScale.Dynamic.caption)
                        .foregroundColor(.textTertiary)
                        // The privacy line now carries the departure-copy exception; don't cut it off.
                        .lineLimit(4)
                }
            }
            .forgeContentCard()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Cycle Health, \(title). \(CyclePrivacy.shortPromise)")
        .accessibilityHint("Opens private cycle tracking from Home")
    }

    private var progress: CGFloat {
        let snap: MenstrualCycleSnapshot = {
            if preferPartner || !cycleStore.settings.enabled {
                if let person = cycleStore.mostTimelyPerson,
                   let s = cycleStore.personSnapshots[person.id] {
                    return s
                }
                return cycleStore.partnerSnapshot
            }
            return cycleStore.snapshot
        }()
        guard let day = snap.dayInCycle else { return 0.12 }
        let len = max(21, min(45, snap.cycleLengthMedian))
        return min(0.95, CGFloat(day) / CGFloat(len))
    }

    private var factChips: [(text: String, color: Color)] {
        if stealthHome { return [] }
        if kindHome { return [("Take it easy", Color.indigo)] }
        if cycleStore.settings.enabled {
            var chips: [(text: String, color: Color)] = [
                ("\(Int(cycleStore.snapshot.confidence * 100))% confidence", accent)
            ]
            if let next = cycleStore.snapshot.nextPeriod {
                chips.append(("Next \(shortDate(next.medianDayKey))", Color.alert))
            }
            return chips
        }
        if !cycleStore.consentedPeople.isEmpty {
            var chips: [(text: String, color: Color)] = cycleStore.consentedPeople.prefix(3).map {
                ($0.role.shortLabel, Color.indigo)
            }
            if let snap = cycleStore.mostTimelyPerson.flatMap({ cycleStore.personSnapshots[$0.id] }) {
                chips.append((snap.phase.shortLabel, accent))
            }
            return chips
        }
        return [("My cycle", Color.alert), ("Support", Color.indigo)]
    }

    private func miniChip(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(FDS.TypeScale.Dynamic.micro)
            .foregroundStyle(color)
            .padding(.horizontal, FDS.Spacing.sm)
            .padding(.vertical, FDS.Spacing.xs)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(color.opacity(0.28), lineWidth: 1))
    }

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = .autoupdatingCurrent
        f.timeZone = .autoupdatingCurrent
        // "Dec 13" in the US, "13 Dec" in the UK.
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return f
    }()

    private func shortDate(_ key: String) -> String {
        guard let d = CycleDayKey.date(from: key) else { return key }
        return Self.shortDateFormatter.string(from: d)
    }
}

struct HomeSupportPulseCard: View {
    @ObservedObject private var cycleStore = MenstrualHealthStore.shared
    var onOpen: () -> Void

    /// One accent for the whole card. The icon used to take the live phase colour
    /// while the card border was hardcoded indigo, so the two fought each other.
    private var pulsePerson: SupportedPerson? { cycleStore.mostTimelyPerson }
    private var pulseSnapshot: MenstrualCycleSnapshot {
        if let id = pulsePerson?.id { return cycleStore.personSnapshots[id] ?? cycleStore.partnerSnapshot }
        return cycleStore.partnerSnapshot
    }
    private var accent: Color { Color(hex: pulseSnapshot.phase.accentHex) }
    private var pulseBriefLine: String {
        if let id = pulsePerson?.id, let brief = cycleStore.personBriefs[id] {
            return brief.headline
        }
        if cycleStore.consentedPeople.count > 1 {
            let others = cycleStore.consentedPeople
                .filter { $0.id != pulsePerson?.id }
                .prefix(2)
                .map(\.displayName)
            if !others.isEmpty {
                return "Also \(others.joined(separator: ", "))"
            }
        }
        return cycleStore.partnerSupportBrief?.headline ?? "Open cycle support"
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: FDS.Spacing.md) {
                Image(systemName: pulseSnapshot.phase.icon)
                    .font(.system(size: FDS.Icon.md, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 40, height: 40)
                    .background(accent.opacity(0.15))
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(cycleStore.consentedPeople.count > 1 ? "SUPPORTING \(cycleStore.consentedPeople.count)" : "SUPPORTING")
                        .forgeSectionLabel()
                    Text("\(pulsePerson?.displayName ?? cycleStore.partnerSettings.displayName) · \(pulseSnapshot.phase.shortLabel)")
                        .font(ForgeType.bodyStrong)
                        .foregroundColor(.textPrimary)
                    Text(pulseBriefLine)
                        .font(ForgeFont.sans(12, relativeTo: .caption))
                        .foregroundColor(.textTertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: FDS.Icon.xs, weight: .semibold))
                    .foregroundColor(.textMuted)
            }
            .forgeContentCard()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Supporting \(pulsePerson?.displayName ?? cycleStore.partnerSettings.displayName). \(pulseSnapshot.phase.shortLabel). \(pulseBriefLine)")
        .accessibilityHint("Opens cycle support")
    }
}
