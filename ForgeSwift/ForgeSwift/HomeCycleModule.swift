import SwiftUI
import ForgeCore

/// Primary entry into Cycle Health. Not a bottom tab — the shell presents the page.
struct HomeCycleModule: View {
    @ObservedObject private var cycleStore = MenstrualHealthStore.shared
    @ObservedObject private var sharing = PartnerCycleSharing.shared
    @EnvironmentObject private var store: AppStore
    var onOpen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title3) private var homeRingSize: CGFloat = 56

    /// Strict supporter-only mode (e.g. a man in a relationship without self cycle tracking).
    /// Must NEVER read unshared personal snapshots or local manual partner guesses.
    private var isPartnerOnly: Bool {
        cycleStore.isPartnerOnlySupporter(for: store.profile.userProfile)
    }

    private var sharedState: PartnerSharedAccessState {
        cycleStore.partnerSharedAccessState
    }

    private var stealthHome: Bool {
        cycleStore.settings.enabled && cycleStore.settings.discretionMode == .stealth
    }

    private var kindHome: Bool {
        cycleStore.settings.enabled && cycleStore.settings.discretionMode == .kind
    }

    private var phase: MenstrualPhase {
        if stealthHome || kindHome || isPartnerOnly { return .unknown }
        if !cycleStore.consentedPeople.isEmpty && !cycleStore.settings.enabled {
            if let person = cycleStore.mostTimelyPerson,
               let snap = cycleStore.personSnapshots[person.id] {
                return snap.phase
            }
            return cycleStore.partnerSnapshot.phase
        }
        return cycleStore.snapshot.phase
    }

    private var accent: Color {
        if stealthHome { return Color.steel }
        if kindHome { return Color.indigo }
        if isPartnerOnly {
            switch sharedState {
            case .shared(_, _, _, let digest, _):
                return digestAccent(digest.phase)
            case .sharingPaused:
                return Color.steel
            case .waitingForShare:
                return Color.indigo
            }
        }
        return Color(hex: phase.accentHex)
    }

    private var ringIcon: String {
        if stealthHome { return "lock.shield.fill" }
        if kindHome { return "heart.fill" }
        if isPartnerOnly {
            switch sharedState {
            case .shared(_, _, _, let digest, _):
                return digestIcon(digest.phase)
            case .sharingPaused:
                return "pause.circle.fill"
            case .waitingForShare:
                return "lock.shield.fill"
            }
        }
        return phase.icon
    }

    private var title: String {
        if stealthHome { return "Forge" }
        if kindHome { return CycleDiscretionMode.kind.lockSafeLine }
        if isPartnerOnly {
            switch sharedState {
            case .shared(_, let ownerName, _, let digest, _):
                if let day = digest.periodDay {
                    return "\(ownerName) · Day \(day)"
                }
                return "Supporting \(ownerName)"
            case .sharingPaused(let ownerName):
                return "Supporting \(ownerName)"
            case .waitingForShare:
                return "Partner Cycle Support"
            }
        }
        if cycleStore.settings.enabled {
            if cycleStore.snapshot.lifeStage != .cycling {
                return cycleStore.snapshot.displayTitle
            }
            if let day = cycleStore.snapshot.dayInCycle {
                return "\(cycleStore.snapshot.phase.label) · Day \(day)"
            }
            return cycleStore.snapshot.displayTitle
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
        if isPartnerOnly {
            switch sharedState {
            case .shared(_, _, _, let digest, let guidance):
                if let card = digest.supportCardLine, !card.isEmpty {
                    return "“\(card)”"
                }
                return guidance.isEmpty ? digest.supportHeadline : guidance
            case .sharingPaused:
                return "Updates are paused — check back when she resumes sharing."
            case .waitingForShare:
                return "Only visible when she shares it with you."
            }
        }
        if cycleStore.settings.enabled {
            if cycleStore.personalViewMode == .aiPowered,
               let forecast = cycleStore.predictiveForecast,
               !forecast.ariaSimpleExplanation.isEmpty {
                return forecast.ariaSimpleExplanation
            }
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
        let ringDimension = ForgeLayout.scaledCap(homeRingSize, base: 56)
        Button {
            ForgeHaptics.play(.selection)
            onOpen()
        } label: {
            VStack(alignment: .leading, spacing: FDS.Spacing.md) {
                HStack {
                    Text(stealthHome || kindHome ? "Today" : (isPartnerOnly ? "Partner Support" : "Cycle"))
                        .forgeSectionLabel()
                    Spacer()
                    Text("Open")
                        .font(FDS.TypeScale.Dynamic.caption)
                        .foregroundStyle(accent)
                }

                HStack(spacing: FDS.Spacing.md) {
                    ZStack {
                        Circle()
                            .stroke(accent.opacity(0.22), lineWidth: ForgeDS.Stroke.compactRing)
                            .frame(width: ringDimension, height: ringDimension)
                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(accent, style: StrokeStyle(lineWidth: ForgeDS.Stroke.compactRing, lineCap: .round))
                            .frame(width: ringDimension, height: ringDimension)
                            .rotationEffect(.degrees(-90))
                            .animation(reduceMotion ? nil : ForgeMotion.sweep, value: progress)
                        Image(systemName: ringIcon)
                            .font(.system(size: FDS.Icon.lg, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
                        Text(title)
                            .font(FDS.TypeScale.Dynamic.title)
                            .monospacedDigit()
                            .foregroundStyle(Color.textPrimary)
                            .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                        Text(subtitle)
                            .font(FDS.TypeScale.Dynamic.caption)
                            .foregroundStyle(Color.textTertiary)
                            // Discreet mode shows the full privacy line, departure-copy exception included.
                            .lineLimit(4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Image(systemName: "chevron.right")
                        .font(.system(size: FDS.Icon.sm, weight: .semibold))
                        .foregroundStyle(Color.textMuted)
                        .accessibilityHidden(true)
                }

                // Facts only. Privacy is the lock line below, so no "Private" chip.
                let chips = factChips
                if !chips.isEmpty {
                    ForgeFlowLayout(spacing: FDS.Spacing.sm, lineSpacing: FDS.Spacing.xs) {
                        ForEach(chips.indices, id: \.self) { i in
                            miniChip(chips[i].text, chips[i].color)
                        }
                    }
                }

                HStack(spacing: FDS.Spacing.xs) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                        .foregroundStyle(Color.vitality)
                        .accessibilityHidden(true)
                    Text(CyclePrivacy.shortPromise)
                        .font(FDS.TypeScale.Dynamic.caption)
                        .foregroundStyle(Color.textTertiary)
                        // The privacy line now carries the departure-copy exception; don't cut it off.
                        .lineLimit(4)
                }
            }
            .forgeContentCard()
        }
        .buttonStyle(ForgePressStyle())
        .privacySensitive(!(stealthHome || kindHome))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(stealthHome ? "Forge. \(CyclePrivacy.shortPromise)" : "Cycle Health, \(title). \(CyclePrivacy.shortPromise)")
        .accessibilityHint("Opens private cycle tracking from Home")
    }

    private var progress: CGFloat {
        // Stealth and Kind modes never encode cycle day into ring sweep.
        if stealthHome { return 0.0 }
        if kindHome { return 0.35 }
        if isPartnerOnly {
            switch sharedState {
            case .shared(_, _, _, let digest, _):
                switch digest.phase {
                case .bleeding: return 0.25
                case .rebuilding: return 0.55
                case .winding: return 0.82
                case .notBleeding: return 0.45
                case .unknown: return 0.0
                }
            case .sharingPaused, .waitingForShare:
                return 0.0
            }
        }
        let snap: MenstrualCycleSnapshot = {
            if !cycleStore.settings.enabled {
                if let person = cycleStore.mostTimelyPerson,
                   let s = cycleStore.personSnapshots[person.id] {
                    return s
                }
                return cycleStore.partnerSnapshot
            }
            return cycleStore.snapshot
        }()
        if snap.lifeStage != .cycling { return 0.25 }
        guard let day = snap.dayInCycle else { return 0.12 }
        let len = max(21, min(45, snap.cycleLengthMedian))
        return min(0.95, CGFloat(day) / CGFloat(len))
    }

    private var factChips: [(text: String, color: Color)] {
        if stealthHome { return [] }
        if kindHome { return [("Take it easy", Color.indigo)] }
        if isPartnerOnly {
            switch sharedState {
            case .shared(_, _, _, let digest, _):
                var chips: [(text: String, color: Color)] = [
                    (digest.phase.label, digestAccent(digest.phase))
                ]
                if digest.phase != .notBleeding {
                    chips.append((digest.energy.label, Color.steel))
                }
                if digest.extraThoughtfulnessHelps {
                    chips.append(("Extra care", Color.indigo))
                }
                return chips
            case .sharingPaused:
                return [("Paused", Color.steel)]
            case .waitingForShare:
                return [("Shared only", Color.indigo)]
            }
        }
        if cycleStore.settings.enabled {
            if cycleStore.snapshot.lifeStage != .cycling {
                return [(cycleStore.snapshot.lifeStage.label, Color.steel)]
            }
            var chips: [(text: String, color: Color)] = [
                (cycleStore.personalViewMode.label, Color.ember),
                ("\(Int(cycleStore.snapshot.confidence * 100))% confidence", accent)
            ]
            if let forecastDate = cycleStore.predictiveForecast?.nextPeriodWindow.likelyDateDisplay {
                chips.append(("Next \(forecastDate)", Color.alert))
            } else if let next = cycleStore.snapshot.nextPeriod {
                chips.append(("Next \(shortDate(next.medianDayKey))", Color.alert))
            }
            if !cycleStore.consentedPeople.isEmpty {
                chips.append(("Partner synced", Color.indigo))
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

    private func digestAccent(_ phase: PartnerCycleDigest.SupportPhase) -> Color {
        switch phase {
        case .bleeding: return Color.alert
        case .rebuilding: return Color.vitality
        case .winding: return Color.indigo
        case .notBleeding: return Color.steel
        case .unknown: return Color.steel
        }
    }

    private func digestIcon(_ phase: PartnerCycleDigest.SupportPhase) -> String {
        switch phase {
        case .bleeding: return "drop.fill"
        case .rebuilding: return "sun.max.fill"
        case .winding: return "moon.fill"
        case .notBleeding: return "heart.fill"
        case .unknown: return "heart.circle"
        }
    }

    private func miniChip(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(FDS.TypeScale.Dynamic.micro)
            .monospacedDigit()
            .foregroundStyle(color)
            .padding(.horizontal, FDS.Spacing.sm)
            .padding(.vertical, FDS.Spacing.xs)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(color.opacity(0.28), lineWidth: ForgeUX.hairline))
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
    @ObservedObject private var sharing = PartnerCycleSharing.shared
    @EnvironmentObject private var store: AppStore
    var onOpen: () -> Void
    @ScaledMetric(relativeTo: .subheadline) private var iconDimension: CGFloat = 40

    private var isPartnerOnly: Bool {
        cycleStore.isPartnerOnlySupporter(for: store.profile.userProfile)
    }

    private var sharedState: PartnerSharedAccessState {
        cycleStore.partnerSharedAccessState
    }

    /// One accent for the whole card. The icon used to take the live phase colour
    /// while the card border was hardcoded indigo, so the two fought each other.
    private var pulsePerson: SupportedPerson? { cycleStore.mostTimelyPerson }
    private var pulseSnapshot: MenstrualCycleSnapshot {
        if let id = pulsePerson?.id { return cycleStore.personSnapshots[id] ?? cycleStore.partnerSnapshot }
        return cycleStore.partnerSnapshot
    }

    private var accent: Color {
        if isPartnerOnly {
            switch sharedState {
            case .shared(_, _, _, let digest, _):
                switch digest.phase {
                case .bleeding: return Color.alert
                case .rebuilding: return Color.vitality
                case .winding: return Color.indigo
                case .notBleeding, .unknown: return Color.steel
                }
            case .sharingPaused, .waitingForShare:
                return Color.indigo
            }
        }
        return Color(hex: pulseSnapshot.phase.accentHex)
    }

    private var iconName: String {
        if isPartnerOnly {
            switch sharedState {
            case .shared(_, _, _, let digest, _):
                switch digest.phase {
                case .bleeding: return "drop.fill"
                case .rebuilding: return "sun.max.fill"
                case .winding: return "moon.fill"
                case .notBleeding, .unknown: return "heart.fill"
                }
            case .sharingPaused: return "pause.circle.fill"
            case .waitingForShare: return "lock.shield.fill"
            }
        }
        return pulseSnapshot.phase.icon
    }

    private var headerTitle: String {
        if isPartnerOnly {
            return "PARTNER SUPPORT"
        }
        return cycleStore.consentedPeople.count > 1 ? "SUPPORTING \(cycleStore.consentedPeople.count)" : "SUPPORTING"
    }

    private var primaryLine: String {
        if isPartnerOnly {
            switch sharedState {
            case .shared(_, let ownerName, _, let digest, _):
                return "\(ownerName) · \(digest.phase.label)"
            case .sharingPaused(let ownerName):
                return "\(ownerName) · Paused"
            case .waitingForShare:
                return "Waiting for her share"
            }
        }
        return "\(pulsePerson?.displayName ?? cycleStore.partnerSettings.displayName) · \(pulseSnapshot.phase.shortLabel)"
    }

    private var pulseBriefLine: String {
        if isPartnerOnly {
            switch sharedState {
            case .shared(_, _, _, let digest, let guidance):
                return guidance.isEmpty ? digest.supportHeadline : guidance
            case .sharingPaused:
                return "She paused updates for now."
            case .waitingForShare:
                return "Only visible when she shares it with you."
            }
        }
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
        let badgeSize = ForgeLayout.scaledCap(iconDimension, base: 40)
        Button {
            ForgeHaptics.play(.selection)
            onOpen()
        } label: {
            HStack(spacing: FDS.Spacing.md) {
                Image(systemName: iconName)
                    .font(.system(size: FDS.Icon.md, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: badgeSize, height: badgeSize)
                    .background(accent.opacity(0.15))
                    .clipShape(Circle())
                    .overlay(Circle().stroke(accent.opacity(0.28), lineWidth: ForgeUX.hairline))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(headerTitle)
                        .forgeSectionLabel()
                    Text(primaryLine)
                        .font(ForgeType.bodyStrong)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                    Text(pulseBriefLine)
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: FDS.Spacing.xs)
                Image(systemName: "chevron.right")
                    .font(.system(size: FDS.Icon.xs, weight: .semibold))
                    .foregroundStyle(Color.textMuted)
                    .accessibilityHidden(true)
            }
            .forgeContentCard()
        }
        .buttonStyle(ForgePressStyle())
        .privacySensitive()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(primaryLine). \(pulseBriefLine)")
        .accessibilityHint("Opens cycle support")
    }
}
