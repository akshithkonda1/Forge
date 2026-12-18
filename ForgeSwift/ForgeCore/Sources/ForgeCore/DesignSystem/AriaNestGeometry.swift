import Foundation

/// B+E nest mix — brand mark.
/// Soft-hex nest + metal sun. Forge orange `#FF4D00` accent. Consumer-friendly.
///
/// Lockstep with Lex `#288` head `b9a3d9355dda20b6dc73902d56b76301179379c2`
/// (`shared/aria-mark.json` / `src/lib/aria-mark.ts`, `kind: soft-hex-field`).
/// `main` JSON is still `ring-field` until Lex `#288` merges — do not invent
/// a second nest JSON. Tip `AriaSigilGeometry` is an older `#274` nest leftover
/// with different numbers; living brand paint uses this type.
public enum AriaNestGeometry: Sendable {

    public static let kind = "soft-hex-field"
    public static let assetName = "AriaMark"
    public static let mixLock = "B+E"
    public static let ringCount = 3
    public static let hexCount = ringCount
    public static let forgeOrangeHex = "FF4D00"
    public static let brandHueLightHex = "FF6B2B"
    public static let pearlHex = "F7F4F0"
    public static let pearlHotHex = "FFFFFF"
    public static let nestFrostHex = "A9D8FF"
    public static let hearthGlowHex = "3A0E12"
    public static let metalCoolHex = "E8EEF4"
    public static let metalMidHex = "C9D2DC"
    /// Ink for the nest lines on a light field. Pearl disappears on paper.
    public static let lightInkHex = "241C18"
    public static let lightFrostHex = "3D5E78"
    /// Inner pearl, mid frost, outer Forge orange accent.
    public static let ringHex: [String] = ["F7F4F0", "A9D8FF", "FF4D00"]
    public static let hearthSpecularMax: Double = 0.55
    public static let paintedOpacityFloor: Double = 0.70
    public static let wordmarkPrimaryMax: Double = 32
    public static let splash = "mark+wordmark"

    /// Frozen TimelineView clock only. Angle lock is `stillPoseAngleDeg`.
    public static let stillPose: Double = 1.72
    public static let stillPoseAngleDeg: Double = 18
    public static let heroMinimumSize: Double = 90
    public static let compactRecommend: Double = 28

    /// Soft nest weave — well under flash. `liquidWaveHz` is Lex `#288`.
    public static let waveformHz: Double = 0.55
    public static let metalRippleHz: Double = 0.45
    public static let liquidWaveHz: Double = 0.42
    /// Watch-safe ceiling. Phone TimelineView must not exceed this. Lex `paintHz`.
    public static let paintHz: Double = 12
    public static let tickHz: Double = paintHz
    public static let tickInterval: Double = 1.0 / 12.0
    /// Spatial wobble ceiling (Watch epilepsy bar).
    public static let maxWobbleHz: Double = 0.15

    public static let strokeWidthCompact: Double = 1.5
    public static let strokeWidthHero: Double = 1.75
    public static let contrastFloor: Double = 0.70
    /// Corner softness — higher is more ellipse-like. Soft nest, not sharp hex.
    public static let cornerRoundness: Double = 0.34
    /// Sun — ~1/3 of nest diameter in the idle lock.
    public static let orbDiameterIdle: Double = 0.22
    public static let orbDiameterSpeaking: Double = 0.245
    /// 6-fold hex bias. Kept low so the nest does not read as a flower.
    public static let hexBiasAmount: Double = 0.06
    /// Path sample count — enough for a rounded hex, cheap on Watch.
    public static let pathSamples = 48
    /// Listening sits between idle and the thinking orbit. Processing is
    /// just under speaking so the four states stay ordered.
    public static let listeningOrbitScale: Double = 1.15
    public static let processingOrbitScale: Double = 0.92
    /// Halo diameter as a fraction of the canvas, before the nest-path
    /// overshoot and the energy stroke. Painters must stay under this.
    public static let glowDiameterCeiling: Double = 0.74
    /// Energy ring is slightly flatter than the width it is given.
    public static let energyHeightScale: Double = 0.94
    /// Floor for the energy stroke as a fraction of the canvas. The compact
    /// stroke width wins when it is thicker.
    public static let energyStrokeFraction: Double = 0.011
    /// `nestRingPoints` stays under this radius. The frame check uses it.
    public static let pathRadiusCap: Double = 1.12

    /// Tight nest around the sun — `#274` / `#275` radii.
    public static let radii: [Double] = [0.46, 0.52, 0.58]
    public static let eccentricity: [Double] = [0.07, 0.05, 0.06]
    public static let tiltDeg: [Double] = [-18, 24, -12]
    public static let phaseOffsets: [Double] = [0.0, 0.33, 0.66]
    public static let ringOpacities: [Double] = [0.88, 0.78, 0.72]
    /// Sign = direction (inner/outer prograde, middle retrograde). Lex `#288`.
    public static let idleOrbitHz: [Double] = [0.16, -0.105, 0.07]
    public static let speakingOrbitHz: [Double] = [0.225, -0.15, 0.1]

    public struct HexPose: Equatable, Sendable {
        public var rx: Double
        public var ry: Double
        public var rotation: Double
        public var opacity: Double
        public var wavePhase: Double
        public var waveAmp: Double
    }

    public struct OrbCorePose: Equatable, Sendable {
        public var sx: Double
        public var sy: Double
        public var glow: Double
        public var highlight: Double
        public var ripple: Double
        public var sheenAngle: Double
        public var metalWarp: Double
        public var diameter: Double
    }

    public struct RingPoint: Equatable, Sendable {
        public var x: Double
        public var y: Double
    }

    /// How alive the nest looks. Reduce Motion idle is all zeros so the
    /// launch still pose stays a flat core and pearl lines.
    public struct NestLife: Equatable, Sendable {
        public var hue: Double
        public var glow: Double
        public var glowDiameter: Double
        public var sheen: Double
        public var coreHeat: Double

        public init(hue: Double, glow: Double, glowDiameter: Double, sheen: Double, coreHeat: Double) {
            self.hue = hue
            self.glow = glow
            self.glowDiameter = glowDiameter
            self.sheen = sheen
            self.coreHeat = coreHeat
        }
    }

    public enum Presence: Equatable, Sendable {
        case idle
        case listening
        case processing
        case speaking
    }

    public static var contrastRingIndices: [Int] {
        ringOpacities.enumerated().compactMap { $0.element >= contrastFloor ? $0.offset : nil }
    }

    /// Compact and hero share the same three-ring nest.
    public static var compactRingIndices: [Int] { Array(0..<ringCount) }

    public static func visibleRingIndices(size: Double) -> [Int] {
        _ = size
        return Array(0..<ringCount)
    }

    public enum SizeTier: Equatable, Sendable {
        case compact, mid, hero
    }

    public static func sizeTier(_ size: Double) -> SizeTier {
        if size <= wordmarkPrimaryMax { return .compact }
        if size >= heroMinimumSize { return .hero }
        return .mid
    }

    /// Compact (≤32) stays still-pose. Mid/hero orbit unless Reduce Motion.
    public static func shouldOrbit(size: Double, reduceMotion: Bool) -> Bool {
        !reduceMotion && sizeTier(size) != .compact
    }

    public static func ringHex(at index: Int) -> String {
        ringHex[clampedIndex(index)]
    }

    /// Cove flicker-wave floor: contract ≥0.70 never paints below 0.70.
    public static func paintedNestOpacity(_ contractOpacity: Double, flicker: Double = 1) -> Double {
        let painted = contractOpacity * flicker
        if contractOpacity >= paintedOpacityFloor {
            return max(paintedOpacityFloor, painted)
        }
        return painted
    }

    /// Inner ring is pearl; outer is Forge orange accent.
    public static func ringIsPearl(_ index: Int) -> Bool {
        index == 0
    }

    public static func ringIsOrangeAccent(_ index: Int) -> Bool {
        index == ringCount - 1
    }

    public static func orbitHz(index: Int, presence: Presence) -> Double {
        let i = clampedIndex(index)
        switch presence {
        case .speaking: return speakingOrbitHz[i]
        case .processing: return speakingOrbitHz[i] * processingOrbitScale
        case .listening: return idleOrbitHz[i] * listeningOrbitScale
        case .idle: return idleOrbitHz[i]
        }
    }

    /// Speaking is fuller; idle keeps a living floor so the mark breathes.
    public static func waveformDrive(presence: Presence, amplitude: Double) -> Double {
        let energy = clamp01(amplitude)
        let boost: Double
        let floor: Double
        switch presence {
        case .speaking:
            boost = 1.0
            floor = 0.22
        case .processing:
            boost = 0.48
            floor = 0.14
        case .listening:
            boost = 0.36
            floor = 0.10
        case .idle:
            boost = 0.16
            floor = 0.12
        }
        return max(floor, energy * boost)
    }

    public static func hex(
        index: Int,
        time: Double,
        presence: Presence,
        reduceMotion: Bool
    ) -> HexPose {
        let i = clampedIndex(index)
        let radius = radii[i]
        let ecc = eccentricity[i]
        let tilt = tiltDeg[i] * .pi / 180
        let phase = phaseOffsets[i] * .pi * 2
        let still = stillPoseAngleDeg * .pi / 180 + phase
        let orbit: Double
        let wavePhase: Double
        let waveAmp: Double
        if reduceMotion {
            orbit = still
            wavePhase = phase
            waveAmp = 0.012
        } else {
            orbit = phase + time * orbitHz(index: i, presence: presence) * .pi * 2
            wavePhase = time * liquidWaveHz * .pi * 2 + phase
            let base: Double
            switch presence {
            case .idle: base = 0.016
            case .listening: base = 0.020
            case .processing: base = 0.024
            case .speaking: base = 0.032
            }
            waveAmp = base + Double(i) * 0.003
        }
        return HexPose(
            rx: radius * (1 + ecc),
            ry: radius * (1 - ecc),
            rotation: tilt + orbit,
            opacity: ringOpacities[i],
            wavePhase: wavePhase,
            waveAmp: waveAmp
        )
    }

    /// Soft orbit plus a restrained nest weave. Reduce Motion returns still.
    public static func livingHex(
        index: Int,
        time: Double,
        presence: Presence,
        amplitude: Double,
        reduceMotion: Bool
    ) -> HexPose {
        var pose = hex(index: index, time: time, presence: presence, reduceMotion: reduceMotion)
        guard !reduceMotion else { return pose }
        let drive = waveformDrive(presence: presence, amplitude: amplitude)
        let i = clampedIndex(index)
        let phase = time * waveformHz * .pi * 2 + phaseOffsets[i] * .pi * 2
        let wave = sin(phase)
        let wave2 = cos(phase * 1.18 + Double(i) * 0.4)
        pose.rx *= 1.0 + wave * 0.012 * drive
        pose.ry *= 1.0 + wave2 * 0.014 * drive
        pose.rotation += wave * 0.008 * drive
        let flicker = 1.0 + drive * 0.06 * (0.55 + 0.45 * wave)
        pose.opacity = paintedNestOpacity(ringOpacities[i], flicker: flicker)
        pose.waveAmp *= 1.0 + 0.35 * drive
        pose.wavePhase += wave * 0.18 * drive
        return pose
    }

    /// Uniform swell while speaking. 1.00 at rest, at most +8%, never a squash.
    public static let speakingScaleCeiling: Double = 0.08
    /// Knee of the soft clamp. Stressed syllables land near +5–6%, peaks at +8%.
    public static let speakingScaleKnee: Double = 1.0

    public static func speakingPhraseDrive(time: Double) -> Double {
        let phrasing = sin(time * 0.55 * .pi * 2)
        let slower = sin(time * 0.37 * .pi * 2 + 1.3)
        return clamp01(0.5 + 0.30 * phrasing + 0.20 * slower)
    }

    /// Fades the hero breath out as the speech swell comes in, so the mark
    /// does not jump when speaking starts or ends.
    public static func heroBreathWhileSpeaking(breath: Double, speechEnvelope: Double) -> Double {
        let eased = clamp01(speechEnvelope)
        return 1 + (breath - 1) * (1 - eased)
    }

    public static func speakingScale(envelope: Double) -> Double {
        let e = clamp01(envelope)
        let k = speakingScaleKnee
        let norm = 1 - exp(-k)
        let shaped = (1 - exp(-k * e)) / norm
        return 1 + speakingScaleCeiling * shaped
    }

    /// Inverse of `speakingScale`, so a scale rate-limit can step the envelope.
    public static func envelope(forSpeakingScale scale: Double) -> Double {
        let k = speakingScaleKnee
        let norm = 1 - exp(-k)
        let shaped = clamp01((scale - 1) / speakingScaleCeiling)
        let inside = 1 - shaped * norm
        if inside <= 0.000001 { return 1 }
        return clamp01(-log(inside) / k)
    }

    /// One-pole speech envelope. Attack is quicker than release. The same
    /// timestamp is idempotent so a view body can sample it twice.
    public struct SpeechEnvelopeFollower: Equatable, Sendable {
        public static let attackSeconds: Double = 0.08
        public static let releaseSeconds: Double = 0.22
        /// 1.5% of core scale per 12 Hz frame.
        public static let maxScaleStep: Double = 0.015

        public var level: Double
        public var lastTime: Double

        public init(level: Double = 0, lastTime: Double = 0) {
            self.level = level
            self.lastTime = lastTime
        }

        public mutating func advance(time: Double, target: Double) -> Double {
            let quantum = AriaNestGeometry.tickInterval
            let bucket = (time / quantum).rounded(.down) * quantum
            // One step per 12 Hz frame. Extra SwiftUI renders in the same
            // bucket must not spend another rate-limit.
            if lastTime != 0, bucket <= lastTime { return level }
            let dt = lastTime == 0 ? quantum : min(0.25, bucket - lastTime)
            let frames = max(1, (dt / quantum).rounded())
            lastTime = bucket
            let clampedTarget = clamp01(target)
            let tau = clampedTarget > level ? Self.attackSeconds : Self.releaseSeconds
            let alpha = dt <= 0 ? 0 : (1 - exp(-dt / tau))
            var next = level + (clampedTarget - level) * alpha
            let currentScale = AriaNestGeometry.speakingScale(envelope: level)
            let proposed = AriaNestGeometry.speakingScale(envelope: next)
            let allowance = Self.maxScaleStep * frames
            let limited = min(currentScale + allowance, max(currentScale - allowance, proposed))
            if abs(limited - proposed) > 1e-9 {
                next = AriaNestGeometry.envelope(forSpeakingScale: limited)
            }
            level = clamp01(next)
            return level
        }
    }

    /// Keeps the speaking envelope across frames. Class storage so two view
    /// updates at one timestamp do not advance the filter twice.
    public final class SpeechEnvelopeClock {
        public var follower = SpeechEnvelopeFollower()

        public init() {}

        public func level(time: Double, speaking: Bool) -> Double {
            let target = speaking ? AriaNestGeometry.speakingPhraseDrive(time: time) : 0
            return follower.advance(time: time, target: target)
        }
    }

    /// Metal sun. Idle is a quiet pearl. Speaking swells evenly with the
    /// speech envelope and does not squash or dip below rest size.
    public static func orbCore(
        time: Double,
        presence: Presence,
        amplitude: Double,
        reduceMotion: Bool,
        speechEnvelope: Double = 0
    ) -> OrbCorePose {
        let diameter: Double
        switch presence {
        case .speaking, .processing: diameter = orbDiameterSpeaking
        case .idle, .listening: diameter = orbDiameterIdle
        }
        if reduceMotion {
            return OrbCorePose(
                sx: 1, sy: 1, glow: 0.48, highlight: 0.66,
                ripple: 0.08, sheenAngle: 0.55, metalWarp: 0,
                diameter: orbDiameterIdle
            )
        }
        if presence == .speaking {
            let scale = speakingScale(envelope: speechEnvelope)
            return OrbCorePose(
                sx: scale, sy: scale, glow: 0.44 + 0.16 * clamp01(speechEnvelope),
                highlight: 0.66, ripple: 0.08, sheenAngle: 0, metalWarp: 0,
                diameter: orbDiameterSpeaking
            )
        }
        let drive = waveformDrive(presence: presence, amplitude: amplitude)
        let phase = time * waveformHz * .pi * 2
        let metalPhase = time * metalRippleHz * .pi * 2
        let wave = sin(phase)
        let wave2 = cos(phase * 1.22 + 0.25)
        let ripple = sin(metalPhase) * 0.55 + sin(metalPhase * 1.35 + 0.7) * 0.45
        let warp = sin(metalPhase * 1.6 + 0.3) * cos(phase * 0.7)
        let breath = 0.008 * sin(time * 0.42 * .pi * 2)
        return OrbCorePose(
            sx: 1.0 + breath + wave * 0.04 * drive + warp * 0.016 * drive,
            sy: 1.0 + breath * 0.85 + wave2 * 0.05 * drive - warp * 0.018 * drive,
            glow: 0.44 + 0.22 * drive + 0.05 * wave * drive,
            highlight: 0.66 + 0.16 * drive,
            ripple: 0.08 + 0.36 * drive * (0.55 + 0.45 * abs(ripple)),
            sheenAngle: metalPhase,
            metalWarp: warp * drive * 0.55,
            diameter: diameter * (1.0 + 0.02 * drive * wave)
        )
    }

    /// Visual life for one frame. Motion-free when `reduceMotion` is set:
    /// idle matches the launch still pose (no halo, no hue). Listening,
    /// thinking, and speaking keep a static tint so the state is still readable.
    /// Compact marks pass a frozen clock and `reduceMotion: false` to show
    /// that tint without starting a TimelineView.
    public static func nestLife(
        presence: Presence,
        amplitude: Double,
        time: Double,
        reduceMotion: Bool,
        speechEnvelope: Double = 0
    ) -> NestLife {
        if reduceMotion {
            switch presence {
            case .idle:
                return NestLife(hue: 0, glow: 0, glowDiameter: 0, sheen: 0, coreHeat: 0)
            case .listening:
                return NestLife(hue: 0.35, glow: 0, glowDiameter: 0, sheen: 0, coreHeat: 0.08)
            case .processing:
                return NestLife(hue: 0.55, glow: 0, glowDiameter: 0, sheen: 0.35, coreHeat: 0.12)
            case .speaking:
                return NestLife(hue: 0.70, glow: 0, glowDiameter: 0, sheen: 0, coreHeat: 0.18)
            }
        }
        let energy = clamp01(amplitude)
        let breath = 0.5 + 0.5 * sin(time * 0.42 * .pi * 2)
        let hue: Double
        let glow: Double
        let glowDiameter: Double
        let sheen: Double
        let coreHeat: Double
        switch presence {
        case .idle:
            hue = 0.28
            glow = 0.42 + 0.14 * breath
            glowDiameter = 0.68
            sheen = 0.15 * breath
            coreHeat = 0.10 + 0.08 * breath
        case .listening:
            hue = 0.62
            glow = 0.50 + 0.38 * energy
            glowDiameter = 0.68 + 0.02 * energy
            sheen = 0.20 + 0.25 * energy
            coreHeat = 0.22 + 0.32 * energy
        case .processing:
            hue = 0.78
            glow = 0.58 + 0.10 * breath
            glowDiameter = 0.70
            sheen = 0.5 + 0.5 * sin(time * 0.42 * .pi * 2)
            coreHeat = 0.32
        case .speaking:
            let voiced = clamp01(speechEnvelope)
            hue = 1
            glow = 0.64 + 0.22 * voiced
            glowDiameter = 0.70 + 0.02 * voiced
            sheen = 0
            coreHeat = 0.40 + 0.12 * voiced
        }
        return NestLife(
            hue: hue,
            glow: glow,
            glowDiameter: min(glowDiameterCeiling, glowDiameter),
            sheen: sheen,
            coreHeat: coreHeat
        )
    }

    public struct RGB: Equatable, Sendable {
        public var r: Double
        public var g: Double
        public var b: Double
    }

    public static func rgb(hex: String) -> RGB {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            r = value >> 16
            g = (value >> 8) & 0xFF
            b = value & 0xFF
        default:
            r = 255
            g = 255
            b = 255
        }
        return RGB(r: Double(r) / 255, g: Double(g) / 255, b: Double(b) / 255)
    }

    /// One color for one stroke. Split translucent strokes composite under
    /// the authored opacity and can fall through the contrast floor.
    public static func mix(_ from: RGB, _ to: RGB, _ t: Double) -> RGB {
        let u = clamp01(t)
        if u <= 0 { return from }
        if u >= 1 { return to }
        return RGB(
            r: from.r + (to.r - from.r) * u,
            g: from.g + (to.g - from.g) * u,
            b: from.b + (to.b - from.b) * u
        )
    }

    public static func ringAccentHex(index: Int, lightField: Bool) -> String {
        if lightField {
            if ringIsPearl(index) { return lightInkHex }
            if ringIsOrangeAccent(index) { return forgeOrangeHex }
            return lightFrostHex
        }
        return ringHex(at: index)
    }

    public static func energyStrokeWidth(size: Double) -> Double {
        max(strokeWidth(size: size), size * energyStrokeFraction)
    }

    /// True when the nest rings and the energy path, including path overshoot,
    /// half the energy stroke, and the hero breath, stay inside the square.
    public static func inkStaysInsideFrame(size: Double, glowDiameter: Double) -> Bool {
        guard size >= 2 else { return true }
        let half = size / 2
        let breath = size >= heroMinimumSize ? 1.028 : 1.0
        let margin = 0.25
        let outer = radii[ringCount - 1] * (1 + eccentricity[ringCount - 1])
        let ringRadius = outer * pathRadiusCap * size / 2
        let ringStroke = strokeWidth(size: size) / 2
        if (ringRadius + ringStroke) * breath >= half - margin { return false }
        let glow = max(0, glowDiameter)
        if glow > glowDiameterCeiling { return false }
        if glow <= 0 { return true }
        let energyRadius = glow * pathRadiusCap * size / 2
        let energyStroke = energyStrokeWidth(size: size) / 2
        return (energyRadius + energyStroke) * breath < half - margin
    }

    public static func strokeWidth(size: Double, index: Int = 0) -> Double {
        _ = index
        let raw = size < heroMinimumSize ? strokeWidthCompact : strokeWidthHero
        return max(strokeWidthCompact, raw)
    }

    /// Unit-circle nest ring. 2-fold weave + a quiet 6-fold hex — not petals.
    public static func nestRingPoints(
        roundness: Double,
        wavePhase: Double,
        waveAmp: Double
    ) -> [RingPoint] {
        let soft = min(0.42, max(0.12, roundness))
        let amp = min(0.05, max(0, waveAmp))
        var points: [RingPoint] = []
        points.reserveCapacity(pathSamples)
        for i in 0..<pathSamples {
            let t = Double(i) / Double(pathSamples)
            let angle = t * .pi * 2
            let hexBias = 1.0 + (1.0 - soft) * hexBiasAmount * cos(6 * angle)
            let weave =
                0.72 * sin(2 * angle + wavePhase)
                + 0.28 * sin(6 * angle - wavePhase * 0.45)
            let liquid = 1.0 + amp * weave
            let r = hexBias * liquid
            points.append(RingPoint(x: r * cos(angle), y: r * sin(angle)))
        }
        return points
    }

    public static func nestRingPoint(
        angle: Double,
        roundness: Double,
        wavePhase: Double,
        waveAmp: Double
    ) -> RingPoint {
        let soft = min(0.42, max(0.12, roundness))
        let amp = min(0.05, max(0, waveAmp))
        let hexBias = 1.0 + (1.0 - soft) * hexBiasAmount * cos(6 * angle)
        let weave =
            0.72 * sin(2 * angle + wavePhase)
            + 0.28 * sin(6 * angle - wavePhase * 0.45)
        let r = hexBias * (1.0 + amp * weave)
        return RingPoint(x: r * cos(angle), y: r * sin(angle))
    }

    private static func clampedIndex(_ index: Int) -> Int {
        max(0, min(ringCount - 1, index))
    }

    private static func clamp01(_ value: Double) -> Double {
        min(1, max(0, value))
    }

    /// MagSafe landscape iOS StandBy surface.
    ///
    /// Apple has no dedicated `WidgetFamily` for StandBy. WidgetKit uses
    /// `systemSmall`, scales it to half the nightstand, and may strip the
    /// container background. Low light uses `WidgetRenderingMode.vibrant`
    /// (red night tint). Do not invent private APIs; do not retarget Home
    /// ring-field chrome onto this face.
    public enum StandBy: Sendable {
        public static let widgetFamilyName = "systemSmall"
        public static let widgetKind = "StandByNestWidget"
        public static let markSize: Double = 96
        public static let nightstandBackgroundHex = "000000"
        public static let clockHex = AriaNestGeometry.pearlHex
        /// Quiet idle — nightstand, not speaking.
        public static let idleAmplitude: Double = 0.16

        /// Reduce Motion and low-light StandBy freeze at still-pose.
        /// Otherwise the nest ticks at `AriaNestGeometry.tickHz` (≤12).
        public static func shouldAnimate(reduceMotion: Bool, nightMode: Bool = false) -> Bool {
            !nightMode && AriaNestGeometry.shouldOrbit(size: markSize, reduceMotion: reduceMotion)
        }

        public static func tickInterval(reduceMotion: Bool, nightMode: Bool = false) -> Double {
            shouldAnimate(reduceMotion: reduceMotion, nightMode: nightMode)
                ? AriaNestGeometry.tickInterval
                : 1
        }
    }
}
