import SwiftUI
import ForgeCore
#if DEBUG
import Darwin
import os
import QuartzCore
#endif

/// Full-screen first boot after the interview. Architectural orbital mark,
/// quiet stage checklist, and editorial copy — never a "Loading 47%" readout,
/// and never spoken ARIA. Zero Metal / TimelineView so sample 0 stays fast.
struct AriaForgePrepView: View {
    var coordinator: OnboardingCoordinator
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AriaSpokenMute.mutedKey) private var spokenMuted = true

    private var orbSize: CGFloat { typeSize.isAccessibilitySize ? 96 : 124 }

    private var orderedMilestones: [AriaForgePrep.Stage] {
        [.profile, .health, .history, .session, .devices]
    }

    var body: some View {
        let stage = coordinator.prepStage
        let progress = coordinator.prepProgress

        ZStack {
            Color.background.ignoresSafeArea()
            ForgeAmbientBackground(step: 3)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                // Flexible frame so the first layout has height. A ScrollView
                // that hugs zero collapsed this stack into Color.background
                // (#09090B) — the launch gate's 87% rgb(9,9,11) blank.
                ScrollView(showsIndicators: false) {
                    content(stage: stage, progress: progress)
                        .frame(maxWidth: .infinity, minHeight: 420)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        #if DEBUG
        .onAppear {
            PrepMark.mark("prepView.onAppear")
            PrepMark.startFirstDisplayTick()
        }
        #endif
    }

    // The mute control sits outside the combined status group so VoiceOver
    // can still reach and toggle it.
    private var topBar: some View {
        HStack {
            Spacer()
            AriaSpokenMuteButton()
        }
        .padding(.horizontal, ForgeLayout.screenInset)
        .padding(.top, FDS.Spacing.sm)
    }

    private func content(stage: AriaForgePrep.Stage, progress: Double) -> some View {
        VStack(spacing: ForgeLayout.blockGap) {
            Spacer(minLength: ForgeLayout.rowGap)

            VStack(spacing: ForgeLayout.blockGap) {
                orbitalMark(stage: stage)
                statusCopy(stage: stage)
            }

            milestoneCard(activeStage: stage)

            Spacer(minLength: ForgeLayout.rowGap)

            progressBlock(stage: stage, progress: progress)
        }
        .padding(.horizontal, ForgeLayout.screenInset)
        .padding(.bottom, FDS.Spacing.xl)
    }

    /// Launch-safe Forge Nest centerpiece using static `LaunchBrandField.ariaMarkAsset`
    /// cradled in pure-SwiftUI `AriaNestGeometry` rings (zero Metal Canvas compile).
    private func orbitalMark(stage: AriaForgePrep.Stage) -> some View {
        let outer = orbSize + 44
        let isReady = stage == .ready
        return ZStack {
            ForEach(0..<AriaNestGeometry.ringCount, id: \.self) { idx in
                let pose = AriaNestGeometry.livingHex(
                    index: idx,
                    time: AriaNestGeometry.stillPose,
                    presence: isReady ? .idle : .processing,
                    amplitude: isReady ? 0.25 : 0.45,
                    reduceMotion: true
                )
                ForgePrepNestRingShape(wavePhase: pose.wavePhase, waveAmp: pose.waveAmp)
                    .stroke(
                        (isReady ? Color.vitality : Color(forgeHex: AriaNestGeometry.ringHex(at: idx)))
                            .opacity(pose.opacity * 0.45),
                        lineWidth: isReady ? ForgeUX.stroke : ForgeUX.hairline
                    )
                    .frame(width: outer * CGFloat(pose.rx), height: outer * CGFloat(pose.ry))
                    .rotationEffect(.radians(pose.rotation))
            }

            Image(LaunchBrandField.ariaMarkAsset)
                .resizable()
                .frame(width: orbSize * 0.72, height: orbSize * 0.72)
        }
        .frame(width: outer, height: outer)
        .animation(reduceMotion ? nil : ForgeMotion.smooth, value: stage)
        .accessibilityHidden(true)
    }

    private func statusCopy(stage: AriaForgePrep.Stage) -> some View {
        VStack(spacing: ForgeLayout.pairGap) {
            Text(stage.eyebrow)
                .forgeSectionLabel(tint: stage == .ready ? Color.vitality : Color.ember)
                .multilineTextAlignment(.center)

            Text(stage.headline)
                .font(ForgeType.pageTitle)
                .foregroundStyle(Color.textPrimary)
                .multilineTextAlignment(.center)
                .forgeWrapping()

            Text(stage.detail(healthConnected: coordinator.prepHealthConnected))
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .multilineTextAlignment(.center)
                .forgeWrapping()
                .padding(.top, ForgeLayout.pairGap)
                .padding(.horizontal, FDS.Spacing.sm)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Prepping Forge")
        .accessibilityValue(stage.headline)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func milestoneCard(activeStage: AriaForgePrep.Stage) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForEach(orderedMilestones, id: \.rawValue) { milestone in
                let isDone = activeStage.rawValue > milestone.rawValue
                let isCurrent = activeStage == milestone
                HStack(spacing: ForgeLayout.rowGap) {
                    milestoneIndicator(isDone: isDone, isCurrent: isCurrent)
                    Text(milestoneLabel(milestone))
                        .font(isCurrent ? HomeType.status : HomeType.body)
                        .foregroundStyle(
                            isDone ? Color.textSecondary : (isCurrent ? Color.textPrimary : Color.textTertiary)
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .forgeContentCard(
            accent: activeStage == .ready ? Color.vitality : Color.ember,
            padding: ForgeLayout.compactCardPadding
        )
        .animation(reduceMotion ? nil : ForgeMotion.smooth, value: activeStage)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func milestoneIndicator(isDone: Bool, isCurrent: Bool) -> some View {
        if isDone {
            Image(systemName: "checkmark.circle.fill")
                .forgeIconFont(FDS.Icon.md, weight: .semibold)
                .foregroundStyle(Color.vitality)
                .frame(width: FDS.Icon.lg, height: FDS.Icon.lg)
        } else if isCurrent {
            ZStack {
                Circle()
                    .stroke(Color.ember.opacity(0.35), lineWidth: ForgeUX.stroke)
                Circle()
                    .fill(Color.ember)
                    .frame(width: 7, height: 7)
            }
            .frame(width: FDS.Icon.lg, height: FDS.Icon.lg)
        } else {
            Circle()
                .stroke(Color.wellBorder, lineWidth: ForgeUX.hairline)
                .frame(width: FDS.Icon.lg, height: FDS.Icon.lg)
        }
    }

    private func milestoneLabel(_ stage: AriaForgePrep.Stage) -> String {
        switch stage {
        case .profile: return "Profile and coaching style"
        case .health:
            return coordinator.prepHealthConnected
                ? "Apple Health baseline"
                : "Personal baseline"
        case .history: return "Nights and recent sessions"
        case .session: return "Today's training brief"
        case .devices: return "Watch, widgets, and reminders"
        case .ready: return "Forge ready"
        }
    }

    private func progressBlock(stage: AriaForgePrep.Stage, progress: Double) -> some View {
        VStack(spacing: ForgeLayout.rowGap) {
            ForgeProgressBar(
                fraction: progress,
                tint: stage == .ready ? Color.vitality : Color.paper,
                height: 4
            )
            .padding(.horizontal, FDS.Spacing.xl)
            .accessibilityHidden(true)

            Text(stage.footer(progress: progress))
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .multilineTextAlignment(.center)
                .forgeWrapping()

            if spokenMuted {
                Text("Voice is muted")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
            }
        }
    }
}

#if DEBUG
/// Throwaway launch probe. The launch gate captures `com.forge.aria` /
/// `prep.watchdog` in `prep_wedge-app.log`. `simctl launch` does not keep
/// app stdout, so the same line is also printed for a local console run.
nonisolated enum PrepMark {
    private static let logger = Logger(subsystem: "com.forge.aria", category: "prep.watchdog")

    static func mark(_ name: String) {
        let line = "[PREPMARK] \(name) t=\(CACurrentMediaTime()) wall=\(wallNow())"
        emit(line)
    }

    /// Kernel process start, so the gap before `appInit` can be separated
    /// from time spent inside the App struct.
    static func markProcessStart() {
        let now = wallNow()
        emit("[PREPMARK] procStart wall=\(processStartWall() ?? "unavailable") now=\(now)")
    }

    private static func emit(_ line: String) {
        logger.info("\(line, privacy: .public)")
        print(line)
        fflush(stdout)
    }

    private static func wallNow() -> String {
        isoFormatter.string(from: Date())
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    private static func processStartWall() -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        let status = mib.withUnsafeMutableBufferPointer { buffer in
            sysctl(buffer.baseAddress, 4, &info, &size, nil, 0)
        }
        guard status == 0 else { return nil }
        let started = info.kp_proc.p_starttime
        let seconds = TimeInterval(started.tv_sec) + TimeInterval(started.tv_usec) / 1_000_000
        return isoFormatter.string(from: Date(timeIntervalSince1970: seconds))
    }

    @MainActor
    static func startFirstDisplayTick() {
        PrepMarkDisplayLink.shared.start()
    }
}

@MainActor
private final class PrepMarkDisplayLink: NSObject {
    static let shared = PrepMarkDisplayLink()
    private var link: CADisplayLink?
    private var fired = false

    func start() {
        guard !fired, link == nil else { return }
        let created = CADisplayLink(target: self, selector: #selector(tick(_:)))
        created.add(to: .main, forMode: .common)
        link = created
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard !fired else { return }
        fired = true
        link.invalidate()
        self.link = nil
        PrepMark.mark("prepView.firstDisplayTick")
    }
}
#endif

private struct ForgePrepNestRingShape: Shape {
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
