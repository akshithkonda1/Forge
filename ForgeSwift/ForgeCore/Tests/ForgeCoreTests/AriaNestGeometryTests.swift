import XCTest
@testable import ForgeCore

/// Locks the B+E nest mark: three soft-hex rings, metal sun, `#FF4D00` accent,
/// Reduce Motion freeze, ≤12 Hz tick. Matches Lex `#288` `soft-hex-field`.
final class AriaNestGeometryTests: XCTestCase {

    func testNestKindAndLock() {
        XCTAssertEqual(AriaNestGeometry.kind, "soft-hex-field")
        XCTAssertEqual(AriaNestGeometry.mixLock, "B+E")
        XCTAssertEqual(AriaNestGeometry.assetName, "AriaMark")
        XCTAssertEqual(AriaNestGeometry.ringCount, 3)
        XCTAssertEqual(AriaNestGeometry.hexCount, 3)
        XCTAssertEqual(AriaNestGeometry.forgeOrangeHex, "FF4D00")
        XCTAssertEqual(AriaNestGeometry.brandHueLightHex, "FF6B2B")
        XCTAssertEqual(AriaNestGeometry.pearlHex, "F7F4F0")
        XCTAssertEqual(AriaNestGeometry.pearlHotHex, "FFFFFF")
        XCTAssertEqual(AriaNestGeometry.nestFrostHex, "A9D8FF")
        XCTAssertEqual(AriaNestGeometry.hearthGlowHex, "3A0E12")
        XCTAssertEqual(AriaNestGeometry.ringHex, ["F7F4F0", "A9D8FF", "FF4D00"])
        XCTAssertEqual(AriaNestGeometry.stillPoseAngleDeg, 18, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.cornerRoundness, 0.34, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.orbDiameterIdle, 0.22, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.orbDiameterSpeaking, 0.245, accuracy: 0.0001)
    }

    func testMatchesLexPR288Contract() {
        XCTAssertEqual(AriaNestGeometry.radii, [0.46, 0.52, 0.58])
        XCTAssertEqual(AriaNestGeometry.eccentricity, [0.07, 0.05, 0.06])
        XCTAssertEqual(AriaNestGeometry.tiltDeg, [-18, 24, -12])
        XCTAssertEqual(AriaNestGeometry.phaseOffsets, [0.0, 0.33, 0.66])
        XCTAssertEqual(AriaNestGeometry.ringOpacities, [0.88, 0.78, 0.72])
        XCTAssertEqual(AriaNestGeometry.idleOrbitHz, [0.16, -0.105, 0.07])
        XCTAssertEqual(AriaNestGeometry.speakingOrbitHz, [0.225, -0.15, 0.1])
        XCTAssertEqual(AriaNestGeometry.liquidWaveHz, 0.42, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.paintHz, 12, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.strokeWidthCompact, 1.5, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.strokeWidthHero, 1.75, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.heroMinimumSize, 90, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.compactRecommend, 28, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.wordmarkPrimaryMax, 32, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.hearthSpecularMax, 0.55, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.paintedOpacityFloor, 0.70, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.splash, "mark+wordmark")
        XCTAssertEqual(AriaNestGeometry.visibleRingIndices(size: 28), [0, 1, 2])
        XCTAssertEqual(AriaNestGeometry.visibleRingIndices(size: 90), [0, 1, 2])
        XCTAssertEqual(AriaNestGeometry.compactRingIndices, [0, 1, 2])
        XCTAssertEqual(AriaNestGeometry.contrastRingIndices, [0, 1, 2])
    }

    func testTickBudgetIsWatchSafe() {
        XCTAssertEqual(AriaNestGeometry.tickHz, 12, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.tickInterval, 1.0 / 12.0, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(AriaNestGeometry.tickHz, 12.0001)
        XCTAssertLessThan(AriaNestGeometry.waveformHz, 1.0)
        XCTAssertLessThan(AriaNestGeometry.metalRippleHz, 1.0)
        XCTAssertLessThan(AriaNestGeometry.liquidWaveHz, 0.5)
        XCTAssertLessThanOrEqual(AriaNestGeometry.maxWobbleHz, 0.15)
    }

    func testStillPoseIgnoresStateAndClock() {
        let idle = AriaNestGeometry.hex(index: 2, time: 1, presence: .idle, reduceMotion: true)
        let talk = AriaNestGeometry.hex(index: 2, time: 40, presence: .speaking, reduceMotion: true)
        XCTAssertEqual(idle.rx, talk.rx, accuracy: 0.0001)
        XCTAssertEqual(idle.ry, talk.ry, accuracy: 0.0001)
        XCTAssertEqual(idle.rotation, talk.rotation, accuracy: 0.0001)
        XCTAssertEqual(idle.opacity, talk.opacity, accuracy: 0.0001)
        XCTAssertEqual(idle.wavePhase, talk.wavePhase, accuracy: 0.0001)
        XCTAssertEqual(idle.waveAmp, talk.waveAmp, accuracy: 0.0001)
    }

    func testHexesMoveWhenAliveAndFreezeWhenReduced() {
        let a = AriaNestGeometry.hex(index: 1, time: 0.4, presence: .idle, reduceMotion: false)
        let b = AriaNestGeometry.hex(index: 1, time: 1.1, presence: .idle, reduceMotion: false)
        XCTAssertFalse(abs(a.rotation - b.rotation) < 0.00001)
        let stillA = AriaNestGeometry.hex(index: 2, time: 1, presence: .speaking, reduceMotion: true)
        let stillB = AriaNestGeometry.hex(index: 2, time: 40, presence: .speaking, reduceMotion: true)
        XCTAssertEqual(stillA.rotation, stillB.rotation, accuracy: 0.0001)
    }

    func testIdleOrbitIsSofterThanSpeaking() {
        XCTAssertGreaterThan(abs(AriaNestGeometry.idleOrbitHz[0]), abs(AriaNestGeometry.idleOrbitHz[2]))
        XCTAssertLessThan(AriaNestGeometry.idleOrbitHz[1], 0)
        for index in 0..<AriaNestGeometry.ringCount {
            XCTAssertGreaterThan(
                abs(AriaNestGeometry.speakingOrbitHz[index]),
                abs(AriaNestGeometry.idleOrbitHz[index])
            )
        }
    }

    func testThreeRingsAtDistinctTilts() {
        var rotations = Set<String>()
        for index in 0..<AriaNestGeometry.ringCount {
            let pose = AriaNestGeometry.hex(
                index: index,
                time: AriaNestGeometry.stillPose,
                presence: .idle,
                reduceMotion: true
            )
            XCTAssertGreaterThan(pose.rx, pose.ry)
            XCTAssertGreaterThan(pose.ry, 0.3)
            XCTAssertLessThan(pose.rx, 1.05)
            rotations.insert(String(format: "%.4f", pose.rotation))
        }
        XCTAssertEqual(rotations.count, AriaNestGeometry.ringCount)
    }

    func testLivingHexFreezesWithReduceMotion() {
        let a = AriaNestGeometry.livingHex(
            index: 1, time: 1, presence: .speaking, amplitude: 0.9, reduceMotion: true
        )
        let b = AriaNestGeometry.livingHex(
            index: 1, time: 40, presence: .speaking, amplitude: 0.9, reduceMotion: true
        )
        let base = AriaNestGeometry.hex(index: 1, time: 1, presence: .speaking, reduceMotion: true)
        XCTAssertEqual(a.rx, b.rx, accuracy: 0.0001)
        XCTAssertEqual(a.ry, b.ry, accuracy: 0.0001)
        XCTAssertEqual(a.rotation, b.rotation, accuracy: 0.0001)
        XCTAssertEqual(a.rx, base.rx, accuracy: 0.0001)
    }

    func testLivingHexAndOrbWaveWhenSpeaking() {
        let a = AriaNestGeometry.livingHex(
            index: 1, time: 0.2, presence: .speaking, amplitude: 0.95, reduceMotion: false
        )
        let b = AriaNestGeometry.livingHex(
            index: 1, time: 0.55, presence: .speaking, amplitude: 0.95, reduceMotion: false
        )
        XCTAssertFalse(
            abs(a.rx - b.rx) < 0.00001
                && abs(a.ry - b.ry) < 0.00001
                && abs(a.rotation - b.rotation) < 0.00001
        )
        let coreA = AriaNestGeometry.orbCore(
            time: 0.2, presence: .speaking, amplitude: 0.95, reduceMotion: false, speechEnvelope: 0.25
        )
        let coreB = AriaNestGeometry.orbCore(
            time: 0.55, presence: .speaking, amplitude: 0.95, reduceMotion: false, speechEnvelope: 0.8
        )
        XCTAssertEqual(coreA.sx, coreA.sy, accuracy: 0.0001)
        XCTAssertEqual(coreB.sx, coreB.sy, accuracy: 0.0001)
        XCTAssertGreaterThan(coreA.sx, 1)
        XCTAssertLessThanOrEqual(coreA.sx, 1.08)
        XCTAssertGreaterThan(coreB.sx, coreA.sx)
        XCTAssertLessThanOrEqual(coreB.sx, 1.08)
        XCTAssertEqual(coreA.diameter, AriaNestGeometry.orbDiameterSpeaking, accuracy: 0.0001)
        let still = AriaNestGeometry.orbCore(
            time: 99, presence: .speaking, amplitude: 0.95, reduceMotion: true
        )
        XCTAssertEqual(still.sx, 1, accuracy: 0.0001)
        XCTAssertEqual(still.sy, 1, accuracy: 0.0001)
        XCTAssertEqual(still.diameter, AriaNestGeometry.orbDiameterIdle, accuracy: 0.0001)
    }

    func testSpeakingDriveIsStrongerThanIdle() {
        XCTAssertGreaterThan(
            AriaNestGeometry.waveformDrive(presence: .speaking, amplitude: 0.8),
            AriaNestGeometry.waveformDrive(presence: .idle, amplitude: 0.8)
        )
        XCTAssertGreaterThan(
            AriaNestGeometry.waveformDrive(presence: .listening, amplitude: 0.8),
            AriaNestGeometry.waveformDrive(presence: .idle, amplitude: 0.8)
        )
    }

    func testHueRhythmIsPearlFrostOrange() {
        XCTAssertEqual(AriaNestGeometry.ringHex(at: 0), "F7F4F0")
        XCTAssertEqual(AriaNestGeometry.ringHex(at: 1), "A9D8FF")
        XCTAssertEqual(AriaNestGeometry.ringHex(at: 2), "FF4D00")
        XCTAssertTrue(AriaNestGeometry.ringIsPearl(0))
        XCTAssertFalse(AriaNestGeometry.ringIsPearl(1))
        XCTAssertTrue(AriaNestGeometry.ringIsOrangeAccent(2))
    }

    func testPaintedOpacityFloorAndCompactStill() {
        XCTAssertEqual(AriaNestGeometry.paintedNestOpacity(0.72, flicker: 0.78), 0.70, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.paintedNestOpacity(0.88, flicker: 1), 0.88, accuracy: 0.0001)
        XCTAssertTrue(AriaNestGeometry.ringOpacities.allSatisfy { $0 >= 0.70 })
        XCTAssertEqual(AriaNestGeometry.sizeTier(32), .compact)
        XCTAssertEqual(AriaNestGeometry.sizeTier(36), .mid)
        XCTAssertEqual(AriaNestGeometry.sizeTier(90), .hero)
        XCTAssertFalse(AriaNestGeometry.shouldOrbit(size: 28, reduceMotion: false))
        XCTAssertTrue(AriaNestGeometry.shouldOrbit(size: 96, reduceMotion: false))
        XCTAssertFalse(AriaNestGeometry.shouldOrbit(size: 96, reduceMotion: true))
        let live = AriaNestGeometry.livingHex(
            index: 2, time: 0.4, presence: .speaking, amplitude: 0.95, reduceMotion: false
        )
        XCTAssertGreaterThanOrEqual(live.opacity, AriaNestGeometry.paintedOpacityFloor)
    }

    func testNestPathIsSoftHexNotFlower() {
        XCTAssertLessThanOrEqual(AriaNestGeometry.hexBiasAmount, 0.07)
        let points = AriaNestGeometry.nestRingPoints(
            roundness: AriaNestGeometry.cornerRoundness,
            wavePhase: 0,
            waveAmp: 0.02
        )
        XCTAssertEqual(points.count, AriaNestGeometry.pathSamples)
        let radii = points.map { hypot($0.x, $0.y) }
        let minR = radii.min() ?? 0
        let maxR = radii.max() ?? 0
        XCTAssertGreaterThan(minR, 0.85)
        XCTAssertLessThan(maxR, 1.12)
        // Flower petals would swing much harder than a restrained nest weave.
        XCTAssertLessThan((maxR - minR) / minR, 0.18)
    }

    func testStandBySurfaceUsesSystemSmallAndNestFaceNotRingField() {
        XCTAssertEqual(AriaNestGeometry.StandBy.widgetFamilyName, "systemSmall")
        XCTAssertEqual(AriaNestGeometry.StandBy.widgetKind, "StandByNestWidget")
        XCTAssertEqual(AriaNestGeometry.kind, "soft-hex-field")
        XCTAssertNotEqual(AriaNestGeometry.kind, AriaRingFieldGeometry.kind)
        XCTAssertEqual(AriaNestGeometry.StandBy.nightstandBackgroundHex, "000000")
        XCTAssertEqual(AriaNestGeometry.StandBy.clockHex, AriaNestGeometry.pearlHex)
        XCTAssertGreaterThanOrEqual(
            AriaNestGeometry.StandBy.markSize,
            AriaNestGeometry.heroMinimumSize
        )
        XCTAssertEqual(AriaNestGeometry.splash, "mark+wordmark")
        XCTAssertEqual(ForgeWidgetLink.standBy, ForgeWidgetLink.today)
    }

    func testStandByNestFreezesForReduceMotionAndNightMode() {
        XCTAssertTrue(AriaNestGeometry.StandBy.shouldAnimate(reduceMotion: false))
        XCTAssertFalse(AriaNestGeometry.StandBy.shouldAnimate(reduceMotion: true))
        XCTAssertFalse(AriaNestGeometry.StandBy.shouldAnimate(reduceMotion: false, nightMode: true))
        XCTAssertEqual(
            AriaNestGeometry.StandBy.tickInterval(reduceMotion: false),
            AriaNestGeometry.tickInterval,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            AriaNestGeometry.StandBy.tickInterval(reduceMotion: true),
            1,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            AriaNestGeometry.StandBy.tickInterval(reduceMotion: false, nightMode: true),
            1,
            accuracy: 0.0001
        )
        XCTAssertLessThanOrEqual(AriaNestGeometry.StandBy.idleAmplitude, 0.22)
    }

    func testNestLifeIdleStillPoseIsFlat() {
        let still = AriaNestGeometry.nestLife(
            presence: .idle, amplitude: 0.9, time: 40, reduceMotion: true
        )
        XCTAssertEqual(still.hue, 0, accuracy: 0.0001)
        XCTAssertEqual(still.glow, 0, accuracy: 0.0001)
        XCTAssertEqual(still.glowDiameter, 0, accuracy: 0.0001)
        XCTAssertEqual(still.sheen, 0, accuracy: 0.0001)
        XCTAssertEqual(still.coreHeat, 0, accuracy: 0.0001)
        let later = AriaNestGeometry.nestLife(
            presence: .idle, amplitude: 0.2, time: 1, reduceMotion: true
        )
        XCTAssertEqual(still, later)
    }

    func testNestLifeStatesAreOrderedAndVoiceReactive() {
        let idle = AriaNestGeometry.nestLife(presence: .idle, amplitude: 0.4, time: 0, reduceMotion: false)
        let listen = AriaNestGeometry.nestLife(presence: .listening, amplitude: 0.2, time: 0, reduceMotion: false)
        let think = AriaNestGeometry.nestLife(presence: .processing, amplitude: 0.4, time: 0, reduceMotion: false)
        let speak = AriaNestGeometry.nestLife(presence: .speaking, amplitude: 0.4, time: 0, reduceMotion: false)
        XCTAssertLessThan(idle.hue, listen.hue)
        XCTAssertLessThan(listen.hue, think.hue)
        XCTAssertLessThan(think.hue, speak.hue)
        XCTAssertLessThan(idle.glow, listen.glow)
        XCTAssertLessThan(listen.glow, think.glow)
        XCTAssertLessThan(think.glow, speak.glow)
        let quiet = AriaNestGeometry.nestLife(presence: .listening, amplitude: 0.05, time: 0.2, reduceMotion: false)
        let loud = AriaNestGeometry.nestLife(presence: .listening, amplitude: 0.95, time: 0.2, reduceMotion: false)
        XCTAssertGreaterThan(loud.glow, quiet.glow)
        XCTAssertGreaterThan(loud.glowDiameter, quiet.glowDiameter)
        for life in [idle, listen, think, speak, quiet, loud] {
            XCTAssertLessThanOrEqual(life.glowDiameter, AriaNestGeometry.glowDiameterCeiling)
        }
    }

    func testNestLifeBreathesAndThinkingSheenMoves() {
        let idleA = AriaNestGeometry.nestLife(presence: .idle, amplitude: 0.2, time: 0.1, reduceMotion: false)
        let idleB = AriaNestGeometry.nestLife(presence: .idle, amplitude: 0.2, time: 1.3, reduceMotion: false)
        XCTAssertNotEqual(idleA.glow, idleB.glow)
        let thinkA = AriaNestGeometry.nestLife(presence: .processing, amplitude: 0.4, time: 0.1, reduceMotion: false)
        let thinkB = AriaNestGeometry.nestLife(presence: .processing, amplitude: 0.4, time: 1.4, reduceMotion: false)
        XCTAssertNotEqual(thinkA.sheen, thinkB.sheen)
        let heldA = AriaNestGeometry.nestLife(presence: .processing, amplitude: 0.4, time: 0.1, reduceMotion: true)
        let heldB = AriaNestGeometry.nestLife(presence: .processing, amplitude: 0.4, time: 9, reduceMotion: true)
        XCTAssertEqual(heldA.sheen, heldB.sheen, accuracy: 0.0001)
        XCTAssertEqual(heldA.glow, 0, accuracy: 0.0001)
        XCTAssertGreaterThan(heldA.hue, 0)
    }

    func testOrbitsStepFromIdleToSpeaking() {
        XCTAssertEqual(AriaNestGeometry.listeningOrbitScale, 1.15, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.processingOrbitScale, 0.92, accuracy: 0.0001)
        for index in 0..<AriaNestGeometry.ringCount {
            let idle = abs(AriaNestGeometry.orbitHz(index: index, presence: .idle))
            let listen = abs(AriaNestGeometry.orbitHz(index: index, presence: .listening))
            let think = abs(AriaNestGeometry.orbitHz(index: index, presence: .processing))
            let speak = abs(AriaNestGeometry.orbitHz(index: index, presence: .speaking))
            XCTAssertLessThan(idle, listen)
            XCTAssertLessThan(listen, think)
            XCTAssertLessThan(think, speak)
        }
    }

    func testInkStaysInsideCompactAndHeroFrames() {
        let sizes = [14.0, 16, 18, 22, 28, 32, 36, 40, 56, 96, 132, 160, 220]
        for size in sizes {
            for presence in [
                AriaNestGeometry.Presence.idle,
                .listening,
                .processing,
                .speaking,
            ] {
                let life = AriaNestGeometry.nestLife(
                    presence: presence, amplitude: 1, time: 0.4, reduceMotion: false
                )
                XCTAssertTrue(
                    AriaNestGeometry.inkStaysInsideFrame(size: size, glowDiameter: life.glowDiameter),
                    "clipped at \(size) \(presence)"
                )
            }
            XCTAssertTrue(AriaNestGeometry.inkStaysInsideFrame(size: size, glowDiameter: 0))
        }
        XCTAssertFalse(
            AriaNestGeometry.inkStaysInsideFrame(size: 14, glowDiameter: 0.95),
            "an oversized energy path must fail the frame check"
        )
    }

    func testSpeakingSwellStaysUniformAndInsideEightPercent() {
        for envelope in [0.0, 0.25, 0.55, 0.7, 1.0] {
            let core = AriaNestGeometry.orbCore(
                time: 3.2, presence: .speaking, amplitude: 0.95,
                reduceMotion: false, speechEnvelope: envelope
            )
            XCTAssertEqual(core.sx, core.sy, accuracy: 0.0001)
            XCTAssertGreaterThanOrEqual(core.sx, 1)
            XCTAssertLessThanOrEqual(core.sx, 1.08)
            XCTAssertEqual(core.diameter, AriaNestGeometry.orbDiameterSpeaking, accuracy: 0.0001)
        }
        let rest = AriaNestGeometry.speakingScale(envelope: 0)
        let full = AriaNestGeometry.speakingScale(envelope: 1)
        XCTAssertEqual(rest, 1, accuracy: 0.0001)
        XCTAssertEqual(full, 1.08, accuracy: 0.0001)
        let life = AriaNestGeometry.nestLife(
            presence: .speaking, amplitude: 0.9, time: 1.2, reduceMotion: false, speechEnvelope: 1
        )
        XCTAssertEqual(life.sheen, 0, accuracy: 0.0001)
        XCTAssertEqual(life.coreHeat, 0.52, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(life.coreHeat, AriaNestGeometry.hearthSpecularMax)
    }

    func testSpeechEnvelopeAttacksFasterThanItReleases() {
        let dt = AriaNestGeometry.tickInterval
        var rising = AriaNestGeometry.SpeechEnvelopeFollower(level: 0.4, lastTime: 1)
        let up = rising.advance(time: 1 + dt, target: 0.5)
        var falling = AriaNestGeometry.SpeechEnvelopeFollower(level: 0.5, lastTime: 1)
        let down = falling.advance(time: 1 + dt, target: 0.4)
        XCTAssertGreaterThan(up - 0.4, 0.5 - down)
        var clock = AriaNestGeometry.SpeechEnvelopeFollower(level: 0, lastTime: 0)
        let once = clock.advance(time: 2, target: 1)
        let twice = clock.advance(time: 2, target: 1)
        XCTAssertEqual(once, twice, accuracy: 0.0001)
        let tick = AriaNestGeometry.tickInterval
        var framed = AriaNestGeometry.SpeechEnvelopeFollower(level: 0, lastTime: 0)
        let frame = framed.advance(time: 10, target: 1)
        let redraw = framed.advance(time: 10 + tick * 0.4, target: 1)
        XCTAssertEqual(frame, redraw, accuracy: 0.0001)
        let later = framed.advance(time: 10 + tick, target: 1)
        XCTAssertGreaterThan(later, frame)
        XCTAssertEqual(AriaNestGeometry.heroBreathWhileSpeaking(breath: 1.028, speechEnvelope: 0), 1.028, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.heroBreathWhileSpeaking(breath: 1.028, speechEnvelope: 1), 1, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.heroBreathWhileSpeaking(breath: 0.972, speechEnvelope: 0.5), 0.986, accuracy: 0.0001)
        let phraseA = AriaNestGeometry.speakingPhraseDrive(time: 0.4)
        let phraseB = AriaNestGeometry.speakingPhraseDrive(time: 0.4 + 1 / 0.55)
        XCTAssertNotEqual(phraseA, phraseB, accuracy: 0.02)
    }

    func testMixIsOneStrokeColor() {
        let pearl = AriaNestGeometry.rgb(hex: AriaNestGeometry.pearlHex)
        let orange = AriaNestGeometry.rgb(hex: AriaNestGeometry.forgeOrangeHex)
        XCTAssertEqual(AriaNestGeometry.mix(pearl, orange, 0), pearl)
        XCTAssertEqual(AriaNestGeometry.mix(pearl, orange, 1), orange)
        let mid = AriaNestGeometry.mix(pearl, orange, 0.5)
        XCTAssertEqual(mid.r, (pearl.r + orange.r) / 2, accuracy: 0.0001)
        XCTAssertEqual(mid.g, (pearl.g + orange.g) / 2, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.ringAccentHex(index: 2, lightField: false), AriaNestGeometry.forgeOrangeHex)
        XCTAssertEqual(AriaNestGeometry.ringAccentHex(index: 0, lightField: true), AriaNestGeometry.lightInkHex)
    }

    func testStrokeNeverDropsBelowCompactFloor() {
        for index in 0..<AriaNestGeometry.ringCount {
            XCTAssertGreaterThanOrEqual(
                AriaNestGeometry.strokeWidth(size: AriaNestGeometry.compactRecommend, index: index),
                AriaNestGeometry.strokeWidthCompact
            )
        }
        XCTAssertGreaterThanOrEqual(
            AriaNestGeometry.strokeWidth(size: AriaNestGeometry.heroMinimumSize),
            AriaNestGeometry.strokeWidthHero
        )
    }
}
