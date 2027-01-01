import SwiftUI
import ForgeCore

// MARK: - AriaNestMarkWatch
//
// Wrist identity mark — the same nest life as the phone. One Canvas inside
// one TimelineView at ≤12 Hz. Glow is two flat fills, no blur. Watch Home
// readiness is `ReadinessRing` only. This view is the brand mark.
//
// Geometry is `AriaNestGeometry` in ForgeCore. Do not invent a second nest.

struct AriaNestMarkWatch: View {
    var presence: AriaNestGeometry.Presence = .idle
    var size: CGFloat = 64
    var amplitude: Double = 0.28

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var luminanceReduced
    @Environment(\.forgeMinimalAnimation) private var minimalAnimation
    @State private var speechClock = AriaNestGeometry.SpeechEnvelopeClock()

    private var lifeStill: Bool {
        reduceMotion || minimalAnimation || luminanceReduced
    }

    private var frozen: Bool {
        lifeStill
            || !AriaNestGeometry.shouldOrbit(size: Double(size), reduceMotion: false)
    }

    var body: some View {
        TimelineView(.animation(
            minimumInterval: frozen ? 1 : AriaNestGeometry.tickInterval,
            paused: frozen
        )) { timeline in
            let t = frozen
                ? AriaNestGeometry.stillPose
                : timeline.date.timeIntervalSinceReferenceDate
            let speaking = presence == .speaking && !frozen
            let speechEnvelope = speechClock.level(time: t, speaking: speaking)
            Canvas { context, canvasSize in
                paint(
                    context: &context,
                    canvasSize: canvasSize,
                    time: t,
                    speechEnvelope: speechEnvelope
                )
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func paint(
        context: inout GraphicsContext,
        canvasSize: CGSize,
        time: Double,
        speechEnvelope: Double
    ) {
        let s = min(canvasSize.width, canvasSize.height)
        guard s >= 2 else { return }
        let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        let orange = Color(forgeHex: AriaNestGeometry.forgeOrangeHex)
        let pearl = Color(forgeHex: AriaNestGeometry.pearlHex)
        let life = AriaNestGeometry.nestLife(
            presence: presence,
            amplitude: amplitude,
            time: time,
            reduceMotion: lifeStill,
            speechEnvelope: speechEnvelope
        )
        for index in AriaNestGeometry.visibleRingIndices(size: Double(s)).reversed() {
            let pose = AriaNestGeometry.livingHex(
                index: index,
                time: time,
                presence: presence,
                amplitude: amplitude,
                reduceMotion: frozen
            )
            let stroke = pearl
            let path = nestPath(
                center: center,
                width: s * pose.rx,
                height: s * pose.ry,
                rotation: pose.rotation,
                wavePhase: pose.wavePhase,
                waveAmp: pose.waveAmp
            )
            let line = CGFloat(AriaNestGeometry.strokeWidth(size: Double(s), index: index))
            if life.hue <= 0 {
                context.stroke(path, with: .color(stroke.opacity(min(1, pose.opacity))), lineWidth: line)
            } else {
                let mixed = AriaNestGeometry.mix(
                    AriaNestGeometry.rgb(hex: AriaNestGeometry.pearlHex),
                    AriaNestGeometry.rgb(hex: AriaNestGeometry.ringAccentHex(index: index, lightField: false)),
                    life.hue
                )
                let tint = Color(red: mixed.r, green: mixed.g, blue: mixed.b)
                context.stroke(path, with: .color(tint.opacity(pose.opacity)), lineWidth: line)
            }
            if AriaNestGeometry.ringIsOrangeAccent(index) && life.glow > 0.01 {
                let energy = nestPath(
                    center: center,
                    width: s * life.glowDiameter,
                    height: s * life.glowDiameter * AriaNestGeometry.energyHeightScale,
                    rotation: pose.rotation,
                    wavePhase: pose.wavePhase,
                    waveAmp: min(0.02, pose.waveAmp)
                )
                context.stroke(
                    energy,
                    with: .color(orange.opacity(min(0.92, 0.4 + life.glow * 0.4))),
                    lineWidth: CGFloat(AriaNestGeometry.energyStrokeWidth(size: Double(s)))
                )
            }
        }

        let core = AriaNestGeometry.orbCore(
            time: time,
            presence: presence,
            amplitude: amplitude,
            reduceMotion: frozen,
            speechEnvelope: speechEnvelope
        )
        let diameter = s * core.diameter
        let body = CGRect(
            x: center.x - diameter * core.sx / 2,
            y: center.y - diameter * core.sy / 2,
            width: diameter * core.sx,
            height: diameter * core.sy
        )
        context.fill(Path(ellipseIn: body), with: .color(orange))
        let heat = min(AriaNestGeometry.hearthSpecularMax, life.coreHeat)
        if heat > 0.01 {
            let hot = diameter * 0.42
            context.fill(
                Path(ellipseIn: CGRect(
                    x: center.x - hot / 2,
                    y: center.y - hot / 2,
                    width: hot,
                    height: hot
                )),
                with: .color(Color(forgeHex: AriaNestGeometry.pearlHotHex).opacity(heat))
            )
        }
    }

    private func nestPath(
        center: CGPoint,
        width: CGFloat,
        height: CGFloat,
        rotation: Double,
        wavePhase: Double,
        waveAmp: Double
    ) -> Path {
        let points = AriaNestGeometry.nestRingPoints(
            roundness: AriaNestGeometry.cornerRoundness,
            wavePhase: wavePhase,
            waveAmp: waveAmp
        )
        let cosR = cos(rotation)
        let sinR = sin(rotation)
        var path = Path()
        for (i, point) in points.enumerated() {
            let x = CGFloat(point.x) * width * 0.5
            let y = CGFloat(point.y) * height * 0.5
            let mapped = CGPoint(
                x: center.x + x * cosR - y * sinR,
                y: center.y + x * sinR + y * cosR
            )
            if i == 0 { path.move(to: mapped) } else { path.addLine(to: mapped) }
        }
        path.closeSubpath()
        return path
    }
}

/// Static, zero-clock Forge Nest emblem for Watch cards and ARIA attributions.
/// Uses the same `AriaNestGeometry` soft-hex proportions and ember hearth core
/// without spinning a `TimelineView` or `Canvas`.
struct AriaNestBadgeWatch: View {
    var size: CGFloat = 18
    var isPulsing: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if isPulsing {
                Circle()
                    .fill(Color(forgeHex: AriaNestGeometry.forgeOrangeHex).opacity(0.28))
                    .frame(width: size * 1.35, height: size * 1.35)
                    .transition(.opacity.combined(with: .scale))
            }

            ForEach(0..<AriaNestGeometry.ringCount, id: \.self) { idx in
                let pose = AriaNestGeometry.livingHex(
                    index: idx,
                    time: AriaNestGeometry.stillPose,
                    presence: isPulsing ? .speaking : .idle,
                    amplitude: isPulsing ? 0.65 : 0.25,
                    reduceMotion: true
                )
                WatchNestBadgeRingShape(wavePhase: pose.wavePhase, waveAmp: pose.waveAmp)
                    .stroke(
                        Color(forgeHex: AriaNestGeometry.ringHex(at: idx))
                            .opacity(min(1, pose.opacity)),
                        lineWidth: max(1, size * (isPulsing ? 0.095 : 0.08))
                    )
                    .frame(width: size * CGFloat(pose.rx), height: size * CGFloat(pose.ry))
                    .rotationEffect(.radians(pose.rotation))
            }

            Circle()
                .fill(Color(forgeHex: AriaNestGeometry.forgeOrangeHex))
                .frame(width: size * (isPulsing ? 0.34 : 0.28), height: size * (isPulsing ? 0.34 : 0.28))
        }
        .frame(width: size, height: size)
        .scaleEffect(isPulsing && !reduceMotion ? 1.12 : 1.0)
        .forgeAnimation(ForgeMotion.snappy, value: isPulsing)
        .accessibilityHidden(true)
    }
}

/// Interactive Watch Nest + Live Device-to-Device Stream Monitor sheet.
/// Opened by tapping any ARIA Nest emblem on Apple Watch.
struct WatchAriaSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ARIAWatchService.self) private var aria
    @Environment(WatchHealthKitManager.self) private var health
    @Environment(ContextEngine.self) private var contextEngine
    @Environment(MindfulnessSessionManager.self) private var session

    var onStartReset: (() -> Void)? = nil

    enum PromptTopic: String, CaseIterable, Identifiable {
        case workout = "Workout pick"
        case sleep = "Sleep tonight"
        case trend = "Readiness note"

        var id: String { rawValue }
    }

    @State private var presence: AriaNestGeometry.Presence = .idle
    @State private var selectedTopic: PromptTopic? = nil
    @State private var topicReply: String? = nil
    private let telemetry = PhoneLinkService.shared.telemetry

    private var streamTint: Color {
        switch telemetry.phase {
        case .live:    return ForgePalette.success
        case .queued:  return ForgePalette.steelLight
        case .standby: return ForgePalette.steel
        case .offline: return ForgePalette.textTertiary
        case .issue:   return ForgePalette.amber
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ForgeDS.Spacing.md) {
                heroHeader

                briefCard

                quickPromptsRow

                if let topicReply {
                    Text(topicReply)
                        .font(ForgeType.Compact.caption)
                        .foregroundStyle(ForgePalette.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(ForgeDS.Spacing.md)
                        .background(
                            RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                                .fill(ForgePalette.surfaceElevated)
                                .overlay(
                                    RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                                        .stroke(ForgePalette.ember.opacity(0.35), lineWidth: 0.75)
                                )
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }

                contextSwitchStrip

                if let rec = aria.recommendation {
                    HapticButton(haptic: .click) {
                        dismiss()
                        onStartReset?()
                    } label: {
                        Label("Start \(rec.durationLabel) \(rec.practice.displayName)", systemImage: rec.practice.symbolName)
                            .font(ForgeFont.sans(13, weight: .semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(rec.practice.accentColor)
                }

                streamMonitorCard
            }
            .padding(.horizontal, 2)
        }
        .navigationTitle("ARIA & Link")
        .forgeAnimation(ForgeMotion.snappy, value: topicReply)
    }

    private var heroHeader: some View {
        VStack(spacing: ForgeDS.Spacing.xs) {
            HapticButton(haptic: .click) {
                cycleNestPulse()
            } label: {
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [ForgePalette.ember.opacity(presence == .idle ? 0.14 : 0.34), Color.clear],
                                center: .center,
                                startRadius: 6,
                                endRadius: 42
                            )
                        )
                        .frame(width: 84, height: 84)
                    AriaNestMarkWatch(presence: presence, size: 64)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(WatchCardPressStyle(scale: 0.94))
            .accessibilityLabel("ARIA Nest")
            .accessibilityHint("Tap to pulse ARIA and refresh guidance.")

            Text(presence == .listening ? "Listening to your rhythms…" : (presence == .speaking ? "Refreshed for right now" : "Tap Nest to refresh"))
                .font(ForgeType.Compact.micro)
                .foregroundStyle(presence == .idle ? ForgePalette.textTertiary : ForgePalette.ember)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var briefCard: some View {
        VStack(alignment: .leading, spacing: ForgeDS.Spacing.xs) {
            Text(aria.greeting)
                .font(ForgeType.Compact.body)
                .foregroundStyle(ForgePalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if !aria.dayBrief.isEmpty {
                Text(aria.dayBrief)
                    .font(ForgeType.Compact.caption)
                    .foregroundStyle(ForgePalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ForgeDS.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                .fill(ForgePalette.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                        .stroke(ForgePalette.ember.opacity(0.28), lineWidth: 0.75)
                )
        )
    }

    private var quickPromptsRow: some View {
        VStack(alignment: .leading, spacing: ForgeDS.Spacing.xs) {
            Text("ASK ARIA")
                .font(ForgeType.Compact.micro)
                .foregroundStyle(ForgePalette.textTertiary)
                .tracking(0.8)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: ForgeDS.Spacing.xs) {
                    ForEach(PromptTopic.allCases) { topic in
                        let active = selectedTopic == topic
                        HapticButton(haptic: .click) {
                            answer(topic: topic)
                        } label: {
                            Text(topic.rawValue)
                                .font(ForgeType.Compact.micro)
                                .foregroundStyle(active ? ForgePalette.ink : ForgePalette.textPrimary)
                                .padding(.horizontal, ForgeDS.Spacing.sm)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(active ? ForgePalette.ember : ForgePalette.surface)
                                        .overlay(
                                            Capsule(style: .continuous)
                                                .stroke(active ? ForgePalette.ember : ForgePalette.border, lineWidth: 0.6)
                                        )
                                )
                        }
                        .buttonStyle(WatchCardPressStyle(scale: 0.95))
                    }
                }
            }
        }
    }

    private var contextSwitchStrip: some View {
        VStack(alignment: .leading, spacing: ForgeDS.Spacing.xs) {
            Text("CONTEXT")
                .font(ForgeType.Compact.micro)
                .foregroundStyle(ForgePalette.textTertiary)
                .tracking(0.8)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: ForgeDS.Spacing.xs) {
                    ForEach(LifestyleMode.allCases) { mode in
                        let active = contextEngine.currentMode == mode
                        HapticButton(haptic: .click) {
                            contextEngine.setMode(active ? nil : mode)
                            cycleNestPulse()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: mode.symbolName)
                                    .font(.system(size: ForgeDS.Icon.xxs, weight: .semibold))
                                Text(mode.displayName)
                                    .font(ForgeType.Compact.micro)
                            }
                            .foregroundStyle(active ? ForgePalette.ink : mode.accentColor)
                            .padding(.horizontal, ForgeDS.Spacing.sm)
                            .padding(.vertical, 5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(active ? mode.accentColor : ForgePalette.surface)
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .stroke(mode.accentColor.opacity(0.4), lineWidth: 0.6)
                                    )
                            )
                        }
                        .buttonStyle(WatchCardPressStyle(scale: 0.95))
                    }
                }
            }
        }
    }

    private func answer(topic: PromptTopic) {
        selectedTopic = topic
        presence = .speaking
        let ctx = aria.lastContext ?? WatchARIAContext()
        switch topic {
        case .workout:
            let suggestion = WorkoutSuggestionEngine.suggest(for: ctx)
            topicReply = "Suggested: \(suggestion.type.displayName) in Zone \(suggestion.targetZone). \(suggestion.reason)"
        case .sleep:
            if let night = health.sleepSummary {
                topicReply = "Last night: \(night.durationLabel) (\(night.deepMinutes.forgeRoundedInt)m deep, \(night.remMinutes.forgeRoundedInt)m REM). Keep wind-down steady tonight."
            } else {
                topicReply = "No recent sleep sample on Watch yet. Keep your watch on overnight for tailored stage guidance."
            }
        case .trend:
            var parts: [String] = []
            if let r = health.readiness {
                parts.append("Readiness \(r.overall) (\(r.band.label))")
            }
            if let hrv = health.hrvRecentMs {
                parts.append("HRV \(hrv.forgeRoundedInt)ms")
            }
            if let rhr = health.restingHeartRate {
                parts.append("RHR \(rhr.forgeRoundedInt)bpm")
            }
            topicReply = parts.isEmpty
                ? "Signals are still warming up — check back once Health data syncs."
                : parts.joined(separator: " · ") + ". " + (aria.recommendation?.reason ?? "Steady pace fits today.")
        }
        Task {
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            presence = .idle
        }
    }

    private var streamMonitorCard: some View {
        VStack(alignment: .leading, spacing: ForgeDS.Spacing.sm) {
            HStack(spacing: ForgeDS.Spacing.xs) {
                Circle()
                    .fill(streamTint)
                    .frame(width: 7, height: 7)
                Text("iPhone Stream")
                    .font(ForgeFont.sans(11.5, weight: .semibold))
                    .foregroundStyle(ForgePalette.textPrimary)
                Spacer(minLength: 0)
                Text(telemetry.phase.label)
                    .font(ForgeType.Compact.micro)
                    .foregroundStyle(streamTint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(streamTint.opacity(0.16)))
            }

            HStack(spacing: ForgeDS.Spacing.xs) {
                statPill(value: "\(telemetry.packetsSent)", label: "Out", tint: ForgePalette.ember)
                statPill(value: "\(telemetry.packetsReceived)", label: "In", tint: ForgePalette.steelLight)
                statPill(
                    value: telemetry.lastRoundTripMs.map { "\($0)ms" } ?? "\(telemetry.contextUpdatesSent)",
                    label: telemetry.lastRoundTripMs != nil ? "RTT" : "Ctx",
                    tint: telemetry.lastRoundTripMs != nil ? ForgePalette.success : ForgePalette.aurora
                )
            }

            VStack(alignment: .leading, spacing: 2) {
                linkMetaRow(
                    "Reachable",
                    telemetry.isReachable ? "Direct" : (telemetry.isCompanionInstalled ? "Background" : "Not installed"),
                    tint: telemetry.isReachable ? ForgePalette.success : ForgePalette.textSecondary
                )
                if let last = telemetry.lastSentAt ?? telemetry.lastInboundAt {
                    linkMetaRow("Last sync", last.formatted(.relative(presentation: .named)), tint: ForgePalette.textSecondary)
                }
                if telemetry.userInfoFallbacks > 0 {
                    linkMetaRow("Fallbacks", "\(telemetry.userInfoFallbacks) context", tint: ForgePalette.amber)
                }
                if let err = telemetry.lastError {
                    Text(err)
                        .font(ForgeType.Compact.micro)
                        .foregroundStyle(ForgePalette.amber)
                        .lineLimit(2)
                }
            }

            HapticButton(haptic: .click) {
                PhoneLinkService.shared.sendHeartbeatPing()
            } label: {
                HStack(spacing: ForgeDS.Spacing.xs) {
                    if telemetry.isPinging {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: ForgeDS.Icon.xs, weight: .semibold))
                    }
                    Text(telemetry.isPinging ? "Pinging iPhone…" : "Ping iPhone link")
                        .font(ForgeFont.sans(12, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(streamTint)
            .disabled(telemetry.isPinging)

            if !telemetry.recentEvents.isEmpty {
                Divider().overlay(ForgePalette.border)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(telemetry.recentEvents.prefix(4)) { event in
                        HStack(spacing: ForgeDS.Spacing.xs) {
                            Image(systemName: event.outbound ? "arrow.up.right" : "arrow.down.left")
                                .font(.system(size: ForgeDS.Icon.xxs, weight: .bold))
                                .foregroundStyle(event.succeeded ? (event.outbound ? ForgePalette.ember : ForgePalette.steelLight) : ForgePalette.amber)
                            Text(event.label)
                                .font(ForgeType.Compact.micro)
                                .foregroundStyle(ForgePalette.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Text(event.transport)
                                .font(ForgeType.Compact.micro)
                                .foregroundStyle(ForgePalette.textTertiary)
                        }
                    }
                }
            }
        }
        .padding(ForgeDS.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                .fill(ForgePalette.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                        .stroke(streamTint.opacity(0.32), lineWidth: 0.75)
                )
        )
    }

    private func statPill(value: String, label: String, tint: Color) -> some View {
        VStack(spacing: 1) {
            Text(value)
                .font(ForgeType.metric(14))
                .foregroundStyle(tint)
                .contentTransition(.numericText())
            Text(label)
                .font(ForgeType.Compact.micro)
                .foregroundStyle(ForgePalette.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: ForgeDS.Radius.sm, style: .continuous)
                .fill(ForgePalette.surfaceElevated)
        )
    }

    private func linkMetaRow(_ label: String, _ value: String, tint: Color) -> some View {
        HStack {
            Text(label)
                .font(ForgeType.Compact.micro)
                .foregroundStyle(ForgePalette.textTertiary)
            Spacer(minLength: 0)
            Text(value)
                .font(ForgeType.Compact.micro)
                .foregroundStyle(tint)
        }
    }

    private func cycleNestPulse() {
        presence = .listening
        aria.refresh(
            health: health,
            context: contextEngine,
            sessionsToday: session.sessionsCompletedToday,
            recentSkip: session.recentSkipReason
        )
        Task {
            try? await Task.sleep(nanoseconds: 550_000_000)
            presence = .speaking
            try? await Task.sleep(nanoseconds: 900_000_000)
            presence = .idle
        }
    }
}

private struct WatchNestBadgeRingShape: Shape {
    var wavePhase: Double
    var waveAmp: Double

    func path(in rect: CGRect) -> Path {
        let points = AriaNestGeometry.nestRingPoints(
            roundness: AriaNestGeometry.cornerRoundness,
            wavePhase: wavePhase,
            waveAmp: waveAmp
        )
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let halfW = rect.width * 0.5
        let halfH = rect.height * 0.5
        var path = Path()
        for (i, pt) in points.enumerated() {
            let mapped = CGPoint(
                x: center.x + CGFloat(pt.x) * halfW,
                y: center.y + CGFloat(pt.y) * halfH
            )
            if i == 0 { path.move(to: mapped) } else { path.addLine(to: mapped) }
        }
        path.closeSubpath()
        return path
    }
}

#Preview("Watch nest idle") {
    ZStack {
        Color.black.ignoresSafeArea()
        AriaNestMarkWatch(presence: .idle, size: 72)
    }
}

#Preview("Watch nest still") {
    ZStack {
        Color.black.ignoresSafeArea()
        AriaNestMarkWatch(presence: .idle, size: 72)
            .environment(\.forgeMinimalAnimation, true)
    }
}
