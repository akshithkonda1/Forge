import SwiftUI
import ForgeCore

/// Compact ARIA mark for avatars, tabs, and cards.
struct ARIAIdentityMark: View {
    var state: AROrbState = .idle
    var mood: ARIAMood = .focused
    var size: CGFloat = 40
    var amplitude: Float = 0.22
    var showsPresence: Bool = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            AuroraOrbView(
                state: state,
                amplitude: amplitude,
                mood: mood,
                size: size,
                followPresence: true
            )
            if showsPresence {
                Circle()
                    .fill(Color(hex: AriaSigilPalette.forgeOrangeHex).opacity(0.9))
                    .frame(width: max(7, size * 0.18), height: max(7, size * 0.18))
                    .offset(x: 1, y: 1)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Procedural nest: the Forge soft-hex mark, alive per ARIA's state.
/// One TimelineView. Soft orbit/wave. Reduce Motion / `forgeMinimalAnimation`
/// freeze at `AriaNestGeometry.stillPose`. Compact marks (≤32 pt) hold that
/// pose too, and paint a static state tint instead of ticking. Idle ticks
/// 4–6 Hz; Chat/voice may use the 12 Hz ceiling. The extra energy ring is
/// one more stroke on the same shader — no blur, no second pipeline. No PNG.
struct AuroraOrbView: View {
    let state: AROrbState
    let amplitude: Float
    var mood: ARIAMood = .focused
    var size: CGFloat = 140
    var followPresence: Bool = false

    /// Idle nest clock. Brand geometry stays `AriaNestGeometry` — only the
    /// TimelineView interval drops while nobody is talking.
    static let idleTickHz: Double = 5
    static let idleTickInterval: Double = 1.0 / 5.0

    private let presence = AriaPresence.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.forgeMinimalAnimation) private var minimalAnimation
    @Environment(\.scenePhase) private var scenePhase
    /// Phrase envelope for the speaking core. A class so a TimelineView
    /// sample at the same timestamp does not step the filter twice.
    @State private var speechClock = AriaNestGeometry.SpeechEnvelopeClock()

    private var resolvedState: AROrbState {
        followPresence && presence.orbState != .idle ? presence.orbState : state
    }

    /// Accessibility and the launch-quiet flag. Background only pauses the
    /// clock (`holdPose`); it does not flatten the ember, so one static frame
    /// still reads the state. Compact size is not included.
    private var lifeStill: Bool {
        reduceMotion || minimalAnimation
    }

    /// No orbit, and no TimelineView. Compact and a background scene stay here.
    private var holdPose: Bool {
        lifeStill
            || scenePhase != .active
            || !AriaNestGeometry.shouldOrbit(size: Double(size), reduceMotion: false)
    }

    private var tick: Double {
        if holdPose { return 1 }
        if resolvedState == .idle { return Self.idleTickInterval }
        return AriaNestGeometry.tickInterval
    }

    var body: some View {
        let _ = mood
        TimelineView(.animation(minimumInterval: tick, paused: holdPose)) { timeline in
            let t = holdPose
                ? AriaNestGeometry.stillPose
                : timeline.date.timeIntervalSinceReferenceDate
            let speaking = AriaNestGeometry.presence(from: resolvedState) == .speaking && !lifeStill && !holdPose
            let speechEnvelope = speechClock.level(time: t, speaking: speaking)
            AriaNestFieldView(
                time: t,
                presence: AriaNestGeometry.presence(from: resolvedState),
                amplitude: amplitude,
                size: size,
                reduceMotion: lifeStill,
                holdPose: holdPose,
                speechEnvelope: speechEnvelope
            )
            .scaleEffect(
                AriaNestGeometry.heroBreathWhileSpeaking(
                    breath: Double(AriaSigilLife.breathScale(
                        time: t,
                        hero: size >= AriaSigilGeometry.heroMinimumSize,
                        reduceMotion: holdPose
                    )),
                    speechEnvelope: speechEnvelope
                )
            )
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            resolvedState == .speaking ? "ARIA speaking"
                : resolvedState == .listening ? "ARIA listening"
                : "ARIA"
        )
        .accessibilityAddTraits(resolvedState == .idle ? [] : .updatesFrequently)
        .onAppear {
            presence.playWelcomeChimeIfNeeded(size: size, reduceMotion: reduceMotion)
        }
    }
}

/// The nest for the launch splash: the same geometry, idle motion and breath
/// as `AuroraOrbView`, with none of its runtime hooks. It never reads
/// `AriaPresence` and never plays the welcome chime. On a hero-sized orb that
/// chime decodes `AriaContextStore` on the main thread and, on device, starts
/// an audio engine and activates the playback session, all inside the
/// launch window. The splash is brand, not ARIA arriving.
struct AriaNestSplashMark: View {
    var size: CGFloat
    var amplitude: Float = 0.22

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.forgeMinimalAnimation) private var minimalAnimation
    @Environment(\.scenePhase) private var scenePhase

    private var lifeStill: Bool {
        reduceMotion || minimalAnimation
    }

    private var holdPose: Bool {
        lifeStill
            || scenePhase != .active
            || !AriaNestGeometry.shouldOrbit(size: Double(size), reduceMotion: false)
    }

    var body: some View {
        TimelineView(.animation(
            minimumInterval: holdPose ? 1 : AuroraOrbView.idleTickInterval,
            paused: holdPose
        )) { timeline in
            let t = holdPose
                ? AriaNestGeometry.stillPose
                : timeline.date.timeIntervalSinceReferenceDate
            AriaNestFieldView(
                time: t,
                presence: AriaNestGeometry.presence(from: .idle),
                amplitude: amplitude,
                size: size,
                reduceMotion: lifeStill,
                holdPose: holdPose
            )
            .scaleEffect(
                AriaSigilLife.breathScale(
                    time: t,
                    hero: size >= AriaSigilGeometry.heroMinimumSize,
                    reduceMotion: holdPose
                )
            )
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Soft-hex nest + metal sun. Single Canvas — one live paint path.
///
/// `rendersAsynchronously: true`: the first nest paint after launch compiles
/// a Metal render pipeline. Drawn synchronously, that compile ran inside the
/// main thread's Core Animation commit on the first Home frame (the tab-bar
/// orb and the Today hero mark), about 130 of 468 samples in the 2.82s
/// prep_wedge main_thread window on 7e26bde0. Async presentation keeps the
/// same paint, geometry and timing source; only where the pixels are
/// encoded changes. Life is extra flat fills on that same shader.
private struct AriaNestFieldView: View {
    let time: TimeInterval
    let presence: AriaNestGeometry.Presence
    let amplitude: Float
    let size: CGFloat
    /// Accessibility / background / minimal. Not compact size.
    let reduceMotion: Bool
    /// Compact and still poses skip the orbit. Life can still tint.
    let holdPose: Bool
    var speechEnvelope: Double = 0

    @Environment(\.colorScheme) private var colorScheme

    private var energy: Double { max(0, min(1, Double(amplitude))) }

    var body: some View {
        let scheme = colorScheme
        Canvas(rendersAsynchronously: true) { context, canvasSize in
            AriaNestCanvas.paint(
                context: &context,
                canvasSize: canvasSize,
                time: time,
                presence: presence,
                amplitude: energy,
                reduceMotion: reduceMotion,
                holdPose: holdPose,
                lightField: scheme == .light,
                speechEnvelope: speechEnvelope
            )
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }
}

/// Shared nest painter (phone Canvas). Watch uses the same geometry.
enum AriaNestCanvas {
    static func paint(
        context: inout GraphicsContext,
        canvasSize: CGSize,
        time: Double,
        presence: AriaNestGeometry.Presence,
        amplitude: Double,
        reduceMotion: Bool,
        holdPose: Bool = false,
        lightField: Bool = false,
        speechEnvelope: Double = 0
    ) {
        let s = min(canvasSize.width, canvasSize.height)
        guard s >= 2 else { return }
        let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        let orange = Color(hex: AriaNestGeometry.forgeOrangeHex)
        let pearl = Color(hex: AriaNestGeometry.pearlHex)
        let pearlHot = Color(hex: AriaNestGeometry.pearlHotHex)
        let life = AriaNestGeometry.nestLife(
            presence: presence,
            amplitude: amplitude,
            time: time,
            reduceMotion: reduceMotion,
            speechEnvelope: speechEnvelope
        )
        let poseHeld = reduceMotion || holdPose
        // Idle + Reduce Motion stays the launch still pose: pearl lines, flat
        // core, no halo. Every other state tints the same three rings.

        for index in AriaNestGeometry.visibleRingIndices(size: Double(s)).reversed() {
            let pose = AriaNestGeometry.livingHex(
                index: index,
                time: time,
                presence: presence,
                amplitude: amplitude,
                reduceMotion: poseHeld
            )
            let stroke = pearl
            let line = CGFloat(AriaNestGeometry.strokeWidth(size: Double(s), index: index))
            let path = nestPath(
                center: center,
                width: s * pose.rx,
                height: s * pose.ry,
                rotation: pose.rotation,
                wavePhase: pose.wavePhase,
                waveAmp: pose.waveAmp
            )
            let opacity = min(1, pose.opacity + 0.06)
            if life.hue <= 0 && !lightField {
                context.stroke(
                    path,
                    with: .color(stroke.opacity(min(1, pose.opacity + 0.06))),
                    lineWidth: line
                )
            } else {
                let baseHex = lightField ? AriaNestGeometry.lightInkHex : AriaNestGeometry.pearlHex
                let mixed = AriaNestGeometry.mix(
                    AriaNestGeometry.rgb(hex: baseHex),
                    AriaNestGeometry.rgb(hex: AriaNestGeometry.ringAccentHex(index: index, lightField: lightField)),
                    life.hue
                )
                let tint = Color(red: mixed.r, green: mixed.g, blue: mixed.b)
                context.stroke(path, with: .color(tint.opacity(opacity)), lineWidth: line)
            }
            // Outer energy ring: same nest path, just outside the weave, so it
            // stays on the stroke shader the launch canvas already compiled.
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

        paintSun(
            context: &context,
            center: center,
            size: s,
            time: time,
            presence: presence,
            amplitude: amplitude,
            reduceMotion: poseHeld,
            life: life,
            pearl: pearl,
            pearlHot: pearlHot,
            orange: orange,
            speechEnvelope: speechEnvelope
        )
    }

    private static func nestPath(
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
            let rx = x * cosR - y * sinR
            let ry = x * sinR + y * cosR
            let mapped = CGPoint(x: center.x + rx, y: center.y + ry)
            if i == 0 {
                path.move(to: mapped)
            } else {
                path.addLine(to: mapped)
            }
        }
        path.closeSubpath()
        return path
    }

    private static func paintSun(
        context: inout GraphicsContext,
        center: CGPoint,
        size: CGFloat,
        time: Double,
        presence: AriaNestGeometry.Presence,
        amplitude: Double,
        reduceMotion: Bool,
        life: AriaNestGeometry.NestLife,
        pearl: Color,
        pearlHot: Color,
        orange: Color,
        speechEnvelope: Double
    ) {
        let core = AriaNestGeometry.orbCore(
            time: time,
            presence: presence,
            amplitude: amplitude,
            reduceMotion: reduceMotion,
            speechEnvelope: speechEnvelope
        )
        let diameter = size * core.diameter
        let bodyW = diameter * core.sx
        let bodyH = diameter * core.sy
        let body = CGRect(
            x: center.x - bodyW / 2,
            y: center.y - bodyH / 2,
            width: bodyW,
            height: bodyH
        )
        // Flat accent core. Speaking warms toward the lighter brand hue
        // with the same envelope. The launch still pose stays Forge orange.
        let coreFill: Color
        if presence == .speaking && !reduceMotion {
            let mixed = AriaNestGeometry.mix(
                AriaNestGeometry.rgb(hex: AriaNestGeometry.forgeOrangeHex),
                AriaNestGeometry.rgb(hex: AriaNestGeometry.brandHueLightHex),
                speechEnvelope
            )
            coreFill = Color(red: mixed.r, green: mixed.g, blue: mixed.b)
        } else {
            coreFill = orange
        }
        if presence == .speaking && !reduceMotion {
            context.fill(Path(ellipseIn: body), with: .color(coreFill))
        } else {
            // Flat accent core. The launch still pose stops here.
            context.fill(Path(ellipseIn: body), with: .color(orange))
        }
        let heat = min(AriaNestGeometry.hearthSpecularMax, life.coreHeat)
        if heat > 0.01 {
            let hotW = bodyW * 0.42
            let hotH = bodyH * 0.42
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - hotW / 2, y: center.y - hotH / 2, width: hotW, height: hotH)),
                with: .color(pearlHot.opacity(heat))
            )
        }
        if life.sheen > 0.02 {
            let angle = life.sheen * .pi * 2
            let reach = bodyW * 0.22
            let dot = min(bodyW, bodyH) * 0.28
            let hx = center.x + CGFloat(cos(angle)) * reach - dot / 2
            let hy = center.y + CGFloat(sin(angle)) * reach - dot / 2
            context.fill(
                Path(ellipseIn: CGRect(x: hx, y: hy, width: dot, height: dot)),
                with: .color(pearl.opacity(0.35 * life.sheen))
            )
        }
    }
}

// MARK: - Press

/// Spring and haptic for controls whose hit target is the nest itself.
/// 0.92 reads on a 32–160 pt mark. Reduce Motion holds scale at 1.
enum AriaNestPress {
    static let scale: CGFloat = 0.92
    static let haptic: ForgeHaptic = .press
}

struct AriaNestPressStyle: ButtonStyle {
    var haptic: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        AriaNestPressBody(configuration: configuration, haptic: haptic)
    }
}

private struct AriaNestPressBody: View {
    let configuration: ButtonStyleConfiguration
    let haptic: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? AriaNestPress.scale : 1)
            .animation(reduceMotion ? nil : ForgeMotion.snappy, value: configuration.isPressed)
            .forgeHaptic(AriaNestPress.haptic, trigger: configuration.isPressed) { _, pressed in
                haptic && pressed
            }
    }
}

// MARK: - Retired gooey hearth (unused — do not ship as the brand mark)

/// Legacy 4-lobe additive ember. Kept so a future cleanup can delete it in one
/// place. Not referenced by `AuroraOrbView` / `ARIAIdentityMark`.
enum AriaSigilEmberLegacy: Sendable {
    static let lobeCount: Int = 4
    static let hearthHex = "FF6A1A"
}

#Preview("ARIA idle") {
    ZStack {
        Color(hex: "000000").ignoresSafeArea()
        AuroraOrbView(state: .idle, amplitude: 0.28, size: 220)
    }
    .environment(AriaPresence.shared)
    .preferredColorScheme(.dark)
}

#Preview("ARIA speaking") {
    ZStack {
        Color(hex: "000000").ignoresSafeArea()
        AuroraOrbView(state: .speaking, amplitude: 0.85, size: 220, followPresence: false)
    }
    .preferredColorScheme(.dark)
}

#Preview("ARIA compact") {
    ZStack {
        Color(hex: "000000").ignoresSafeArea()
        HStack(spacing: FDS.Spacing.xl) {
            AuroraOrbView(state: .idle, amplitude: 0.2, size: 22, followPresence: false)
            AuroraOrbView(state: .idle, amplitude: 0.2, size: 44, followPresence: false)
            AuroraOrbView(state: .listening, amplitude: 0.5, size: 58, followPresence: false)
        }
    }
    .preferredColorScheme(.dark)
}

#Preview("ARIA still-pose") {
    ZStack {
        Color(hex: "000000").ignoresSafeArea()
        AuroraOrbView(state: .idle, amplitude: 0.3, size: 220, followPresence: false)
            .environment(\.forgeMinimalAnimation, true)
    }
    .preferredColorScheme(.dark)
}

#Preview("ARIA states") {
    ZStack {
        Color.background.ignoresSafeArea()
        HStack(spacing: 28) {
            stateMark(.idle, 0.2, "Idle")
            stateMark(.listening, 0.85, "Listen")
            stateMark(.processing, 0.4, "Think")
            stateMark(.speaking, 0.9, "Speak")
        }
    }
    .preferredColorScheme(.dark)
}

#Preview("ARIA light") {
    ZStack {
        Color.paper.ignoresSafeArea()
        HStack(spacing: 28) {
            AuroraOrbView(state: .idle, amplitude: 0.2, size: 96, followPresence: false)
            AuroraOrbView(state: .listening, amplitude: 0.8, size: 96, followPresence: false)
            AuroraOrbView(state: .speaking, amplitude: 0.85, size: 32, followPresence: false)
        }
    }
    .preferredColorScheme(.light)
}

@ViewBuilder
private func stateMark(_ state: AROrbState, _ amplitude: Float, _ title: String) -> some View {
    VStack(spacing: 8) {
        AuroraOrbView(state: state, amplitude: amplitude, size: 96, followPresence: false)
        Text(title)
            .font(.caption)
            .foregroundStyle(Color.paper)
    }
}

