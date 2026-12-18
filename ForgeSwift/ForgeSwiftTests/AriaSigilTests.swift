import XCTest
import SwiftUI
import UIKit
@testable import ForgeSwift
import ForgeCore

/// Living brand mark = B+E nest in `AriaNestGeometry` (Lex `#288`).
/// Tip `AriaSigilGeometry` is the older `#274` nest leftover on main.
final class AriaSigilTests: XCTestCase {

    func testThreeEllipsesOrangeAndStillPose() {
        XCTAssertEqual(AriaSigilGeometry.kind, "soft-hex-field")
        XCTAssertEqual(AriaSigilGeometry.cornerRoundness, 0.34, accuracy: 0.0001)
        XCTAssertEqual(AriaSigilGeometry.assetName, "AriaMark")
        XCTAssertEqual(AriaSigilGeometry.ringCount, 3)
        XCTAssertEqual(AriaSigilGeometry.ellipseCount, 3)
        XCTAssertEqual(AriaSigilGeometry.hexCount, 3)
        XCTAssertEqual(AriaSigilGeometry.forgeOrangeHex, "FF4D00")
        XCTAssertEqual(AriaSigilGeometry.brandHueLightHex, "FF6B2B")
        XCTAssertEqual(AriaSigilPalette.forgeOrangeHex, "FF4D00")
        XCTAssertEqual(AriaSigilPalette.emberHex, "FF4D00")
        XCTAssertEqual(AriaSigilGeometry.stillPoseAngleDeg, 18, accuracy: 0.0001)
        let a = AriaSigilGeometry.ellipse(index: 0, time: AriaSigilGeometry.stillPose, state: .idle, reduceMotion: true)
        let b = AriaSigilGeometry.ellipse(index: 0, time: 99, state: .idle, reduceMotion: true)
        XCTAssertEqual(a.rx, b.rx, accuracy: 0.0001)
        XCTAssertEqual(a.ry, b.ry, accuracy: 0.0001)
        XCTAssertEqual(a.rotation, b.rotation, accuracy: 0.0001)
        XCTAssertEqual(a.opacity, b.opacity, accuracy: 0.0001)
    }

    func testStillPoseIgnoresStateAndClock() {
        let idle = AriaSigilGeometry.ellipse(index: 2, time: 1, state: .idle, reduceMotion: true)
        let talk = AriaSigilGeometry.ellipse(index: 2, time: 40, state: .speaking, reduceMotion: true)
        XCTAssertEqual(idle.rx, talk.rx, accuracy: 0.0001)
        XCTAssertEqual(idle.ry, talk.ry, accuracy: 0.0001)
        XCTAssertEqual(idle.rotation, talk.rotation, accuracy: 0.0001)
    }

    func testIdleSpinIsSofterThanSpeaking() {
        XCTAssertLessThan(AriaSigilGeometry.idleSpinHz, AriaSigilGeometry.speakingSpinHz)
        XCTAssertEqual(AriaSigilGeometry.idleSpinHz, 0.05, accuracy: 0.0001)
        XCTAssertEqual(AriaSigilGeometry.speakingSpinHz, 0.09, accuracy: 0.0001)
    }

    func testEllipsesMoveWhenAliveAndFreezeWhenReduced() {
        let a = AriaSigilGeometry.ellipse(index: 1, time: 0.4, state: .idle, reduceMotion: false)
        let b = AriaSigilGeometry.ellipse(index: 1, time: 1.1, state: .idle, reduceMotion: false)
        XCTAssertFalse(
            abs(a.rotation - b.rotation) < 0.00001
                && abs(a.rx - b.rx) < 0.00001
                && abs(a.ry - b.ry) < 0.00001
        )
        let stillA = AriaSigilGeometry.ellipse(index: 2, time: 1, state: .speaking, reduceMotion: true)
        let stillB = AriaSigilGeometry.ellipse(index: 2, time: 40, state: .speaking, reduceMotion: true)
        XCTAssertEqual(stillA.rotation, stillB.rotation, accuracy: 0.0001)
    }

    func testThreeEllipsesOverlapAtDistinctTilts() {
        var rotations = Set<String>()
        for index in 0..<AriaSigilGeometry.ellipseCount {
            let pose = AriaSigilGeometry.ellipse(
                index: index,
                time: AriaSigilGeometry.stillPose,
                state: .idle,
                reduceMotion: true
            )
            XCTAssertGreaterThan(pose.rx, pose.ry)
            XCTAssertGreaterThan(pose.ry, 0.3)
            XCTAssertLessThan(pose.rx, 1.05)
            rotations.insert(String(format: "%.4f", pose.rotation))
        }
        XCTAssertEqual(rotations.count, AriaSigilGeometry.ellipseCount)
    }

    func testAlwaysShowsThreeEllipses() {
        XCTAssertEqual(AriaSigilGeometry.radii, [0.46, 0.52, 0.58])
        XCTAssertEqual(AriaSigilGeometry.ringOpacities, [0.88, 0.78, 0.62])
        XCTAssertEqual(AriaSigilGeometry.contrastFloor, 0.70, accuracy: 0.0001)
        XCTAssertEqual(AriaSigilGeometry.strokeWidthCompact, 1.35, accuracy: 0.0001)
        XCTAssertEqual(AriaSigilGeometry.strokeWidthHero, 1.6, accuracy: 0.0001)
        XCTAssertEqual(AriaSigilGeometry.visibleRingIndices(size: 28), [0, 1, 2])
        XCTAssertEqual(AriaSigilGeometry.visibleRingIndices(size: 90), [0, 1, 2])
        XCTAssertEqual(AriaSigilGeometry.compactRingIndices, [0, 1, 2])
        for index in 0..<AriaSigilGeometry.ellipseCount {
            XCTAssertGreaterThanOrEqual(
                AriaSigilGeometry.strokeWidth(size: AriaSigilGeometry.compactRecommend, index: index),
                AriaSigilGeometry.strokeWidthCompact
            )
        }
    }

    func testRingFieldContractMatchesWatchNest() {
        XCTAssertEqual(AriaSigilGeometry.kind, "soft-hex-field")
        XCTAssertEqual(AriaSigilGeometry.assetName, "AriaMark")
        XCTAssertEqual(AriaSigilGeometry.ringCount, 3)
        // Tip leftover `#274` nest — not the 5-ellipse JSON ring-field.
        XCTAssertEqual(AriaSigilGeometry.radii, [0.46, 0.52, 0.58])
        XCTAssertEqual(AriaSigilGeometry.eccentricity, [0.07, 0.05, 0.06])
        XCTAssertEqual(AriaSigilGeometry.tiltDeg, [-18, 24, -12])
        XCTAssertEqual(AriaSigilGeometry.phaseOffsets, [0.0, 0.33, 0.66])
        XCTAssertEqual(AriaSigilGeometry.ringOpacities, [0.88, 0.78, 0.62])
        XCTAssertEqual(AriaSigilGeometry.idleSpinHz, 0.05, accuracy: 0.0001)
        XCTAssertEqual(AriaSigilGeometry.speakingSpinHz, 0.09, accuracy: 0.0001)
        XCTAssertEqual(AriaSigilGeometry.stillPoseAngleDeg, 18, accuracy: 0.0001)
        XCTAssertEqual(AriaSigilGeometry.strokeWidthCompact, 1.35, accuracy: 0.0001)
        XCTAssertEqual(AriaSigilGeometry.strokeWidthHero, 1.6, accuracy: 0.0001)
        XCTAssertEqual(AriaSigilGeometry.heroMinimumSize, 90)
        XCTAssertEqual(AriaSigilGeometry.compactRecommend, 28)
        XCTAssertEqual(AriaSigilGeometry.forgeOrangeHex, "FF4D00")
    }

    func testMeetCopyIsARIANotAForgePairing() {
        XCTAssertEqual(AriaMeetCopy.eyebrow, "Your lifestyle coach")
        XCTAssertFalse(AriaMeetCopy.eyebrow.localizedCaseInsensitiveContains("Adaptive Recovery"))
        XCTAssertEqual(AriaMeetCopy.title, "This is ARIA")
        XCTAssertTrue(AriaMeetCopy.lead.contains("designed for Forge"))
        XCTAssertFalse(AriaMeetCopy.lead.contains(AriaMeetCopy.pairingForbidden))
        XCTAssertFalse(AriaMeetCopy.title.contains("FORGE"))
        XCTAssertEqual(AriaMeetCopy.capabilities.count, 4)
        XCTAssertTrue(AriaMeetCopy.capabilities.allSatisfy { !$0.icon.isEmpty && !$0.title.isEmpty })
    }

    func testPaletteStaysPreciousNotNeon() {
        XCTAssertEqual(AriaSigilPalette.goldHex, "C9A36A")
        XCTAssertEqual(AriaSigilPalette.voidDeepHex, "030207")
        XCTAssertEqual(AriaSigilPalette.bloodHex, "4A1018")
        XCTAssertEqual(AriaSigilPalette.ivoryHex, "F3EBDD")
        XCTAssertEqual(AriaSigilPalette.emberHex, "FF4D00")
        XCTAssertNotEqual(AriaSigilPalette.photonPrimary(for: .energized), "00D2FF")
        XCTAssertNotEqual(AriaSigilPalette.photonPrimary(for: .focused), "22C55E")
    }

    func testRetiredEmberIsNotTheBrandMark() {
        XCTAssertEqual(AriaSigilEmberLegacy.lobeCount, 4)
        XCTAssertEqual(AriaSigilEmberLegacy.hearthHex, "FF6A1A")
        XCTAssertNotEqual(AriaSigilEmberLegacy.hearthHex, AriaSigilGeometry.forgeOrangeHex)
        XCTAssertNotEqual(AriaSigilEmberLegacy.lobeCount, AriaSigilGeometry.ellipseCount)
        XCTAssertNotEqual(AriaSigilEmberLegacy.lobeCount, AriaNestGeometry.ringCount)
    }

    @MainActor
    func testInteractiveNestRendersEachStateInsideItsFrame() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("aria-nest-shots", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let states: [(AROrbState, Float, String)] = [
            (.idle, 0.22, "idle"),
            (.listening, 0.92, "listening"),
            (.processing, 0.45, "thinking"),
            (.speaking, 0.9, "speaking"),
        ]
        for (state, amplitude, name) in states {
            let image = try Self.renderNest(state: state, amplitude: amplitude, size: 180, light: false, reduceMotion: false)
            XCTAssertEqual(image.size.width, 180, accuracy: 1)
            XCTAssertEqual(image.size.height, 180, accuracy: 1)
            XCTAssertGreaterThan(Self.brightness(image, x: 0.5, y: 0.5), Self.brightness(image, x: 0.02, y: 0.02))
            try Self.writePNG(image, to: dir.appendingPathComponent("\(name).png"))
        }
        let compact = try Self.renderNest(state: .listening, amplitude: 0.8, size: 32, light: false, reduceMotion: false)
        XCTAssertEqual(compact.size.width, 32, accuracy: 1)
        XCTAssertGreaterThan(Self.brightness(compact, x: 0.5, y: 0.5), 0.05)
        try Self.writePNG(compact, to: dir.appendingPathComponent("compact-listening.png"))

        let light = try Self.renderNest(state: .speaking, amplitude: 0.8, size: 120, light: true, reduceMotion: false)
        let center = Self.sample(light, x: 0.5, y: 0.5)
        XCTAssertGreaterThan(center.r, center.b)
        try Self.writePNG(light, to: dir.appendingPathComponent("light-speaking.png"))

        let still = try Self.renderNest(state: .idle, amplitude: 0.3, size: 180, light: false, reduceMotion: true)
        try Self.writePNG(still, to: dir.appendingPathComponent("reduce-motion.png"))
        print("ARIA nest shots: \(dir.path)")
    }

    @MainActor
    private static func renderNest(
        state: AROrbState,
        amplitude: Float,
        size: CGFloat,
        light: Bool,
        reduceMotion: Bool
    ) throws -> UIImage {
        let view = AuroraOrbView(state: state, amplitude: amplitude, size: size, followPresence: false)
            .frame(width: size, height: size)
            .background(Color(hex: light ? "F7F4F0" : "09090B"))
            .environment(\.forgeMinimalAnimation, reduceMotion)
            .environment(\.colorScheme, light ? .light : .dark)
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: size, height: size)
        renderer.scale = 2
        return try XCTUnwrap(renderer.uiImage, "nest did not render \(state)")
    }

    private static func writePNG(_ image: UIImage, to url: URL) throws {
        try XCTUnwrap(image.pngData()).write(to: url)
    }

    private static func brightness(_ image: UIImage, x: CGFloat, y: CGFloat) -> CGFloat {
        let sample = sample(image, x: x, y: y)
        return (sample.r + sample.g + sample.b) / 3
    }

    private static func sample(_ image: UIImage, x: CGFloat, y: CGFloat) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        guard let cg = image.cgImage else { return (0, 0, 0) }
        let px = min(cg.width - 1, max(0, Int((x * CGFloat(cg.width)).rounded(.down))))
        let py = min(cg.height - 1, max(0, Int((y * CGFloat(cg.height)).rounded(.down))))
        guard let data = cg.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else { return (0, 0, 0) }
        let bpp = max(1, cg.bitsPerPixel / 8)
        let i = py * cg.bytesPerRow + px * bpp
        let a = CGFloat(ptr[i]) / 255
        let b = CGFloat(ptr[i + 1]) / 255
        let c = CGFloat(ptr[i + 2]) / 255
        if cg.bitmapInfo.contains(.byteOrder32Little) || cg.alphaInfo == .premultipliedFirst || cg.alphaInfo == .first {
            return (c, b, a)
        }
        return (a, b, c)
    }

    func testInteractiveNestPressAndFlatGlow() throws {
        XCTAssertEqual(AriaNestPress.scale, 0.92, accuracy: 0.0001)
        XCTAssertEqual(AriaNestPress.haptic, .press)
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ForgeSwift/AuroraOrbComponents.swift")
        let src = try String(contentsOf: url, encoding: .utf8)
        let paint = src.split(separator: "enum AriaNestCanvas").dropFirst().first.map(String.init) ?? ""
        XCTAssertFalse(paint.contains(".blur"))
        XCTAssertFalse(paint.contains("radialGradient"))
        XCTAssertTrue(paint.contains("context.fill(Path(ellipseIn: body), with: .color(orange))"))
        XCTAssertTrue(paint.contains("let stroke = pearl"))
        XCTAssertTrue(paint.contains("AriaNestGeometry.lightInkHex"))
        XCTAssertEqual(AriaNestGeometry.lightInkHex, "241C18")
        XCTAssertEqual(AriaNestGeometry.glowDiameterCeiling, 0.86, accuracy: 0.0001)
    }

    func testBrandMarkIsBENestNotRingField() {
        XCTAssertEqual(AriaNestGeometry.kind, "soft-hex-field")
        XCTAssertEqual(AriaNestGeometry.mixLock, "B+E")
        // Tip leftover after main's `#274` nest landed in `AriaSigilGeometry`.
        // Same kind name, older numbers. Living paint uses `AriaNestGeometry`.
        XCTAssertEqual(AriaSigilGeometry.kind, "soft-hex-field")
        XCTAssertEqual(AriaNestGeometry.ringCount, 3)
        XCTAssertEqual(AriaSigilGeometry.ringCount, 3)
        XCTAssertEqual(AriaNestGeometry.forgeOrangeHex, AriaSigilGeometry.forgeOrangeHex)
        XCTAssertEqual(AriaNestGeometry.tickHz, 12, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.paintHz, 12, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.ringOpacities, [0.88, 0.78, 0.72])
        XCTAssertEqual(AriaSigilGeometry.ringOpacities, [0.88, 0.78, 0.62])
        XCTAssertNotEqual(AriaNestGeometry.ringOpacities, AriaSigilGeometry.ringOpacities)
        XCTAssertEqual(AriaNestGeometry.speakingOrbitHz, [0.225, -0.15, 0.1])
        XCTAssertEqual(AriaSigilGeometry.speakingOrbitHz, [0.275, -0.1875, 0.12])
        XCTAssertEqual(AriaNestGeometry.strokeWidthCompact, 1.5, accuracy: 0.0001)
        XCTAssertEqual(AriaSigilGeometry.strokeWidthCompact, 1.35, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.strokeWidthHero, 1.75, accuracy: 0.0001)
        XCTAssertEqual(AriaNestGeometry.ringHex, ["F7F4F0", "A9D8FF", "FF4D00"])
    }

    func testNestPresenceMapsFromOrbState() {
        XCTAssertEqual(AriaNestGeometry.presence(from: .idle), .idle)
        XCTAssertEqual(AriaNestGeometry.presence(from: .listening), .listening)
        XCTAssertEqual(AriaNestGeometry.presence(from: .processing), .processing)
        XCTAssertEqual(AriaNestGeometry.presence(from: .speaking), .speaking)
    }

    func testNestStillPoseAndLivingMotion() {
        let stillA = AriaNestGeometry.livingHex(
            index: 1, time: 1, presence: .speaking, amplitude: 0.9, reduceMotion: true
        )
        let stillB = AriaNestGeometry.livingHex(
            index: 1, time: 40, presence: .speaking, amplitude: 0.9, reduceMotion: true
        )
        XCTAssertEqual(stillA.rotation, stillB.rotation, accuracy: 0.0001)
        let liveA = AriaNestGeometry.livingHex(
            index: 1, time: 0.2, presence: .idle, amplitude: 0.3, reduceMotion: false
        )
        let liveB = AriaNestGeometry.livingHex(
            index: 1, time: 1.2, presence: .idle, amplitude: 0.3, reduceMotion: false
        )
        XCTAssertFalse(abs(liveA.rotation - liveB.rotation) < 0.00001)
    }

    func testNestPalettePearls() {
        XCTAssertEqual(AriaSigilPalette.pearlHex, "F7F4F0")
        XCTAssertEqual(AriaSigilPalette.pearlHotHex, "FFFFFF")
        XCTAssertTrue(AriaNestGeometry.ringIsPearl(0))
        XCTAssertTrue(AriaNestGeometry.ringIsOrangeAccent(2))
        XCTAssertEqual(AriaSigilPalette.nestFrostHex, "A9D8FF")
        XCTAssertFalse(AriaNestGeometry.shouldOrbit(size: 32, reduceMotion: false))
    }

    func testPearlCoreAndWatchHueRhythm() {
        XCTAssertEqual(AriaSigilGeometry.pearlHex, "F7F4F0")
        XCTAssertEqual(AriaSigilGeometry.pearlHotHex, "FFFFFF")
        XCTAssertEqual(AriaSigilPalette.pearlHex, "F7F4F0")
        // Watch nest: first compact ring is pearl, then orange-light, then orange.
        XCTAssertTrue(AriaSigilGeometry.ringIsPearl(0))
        XCTAssertFalse(AriaSigilGeometry.ringIsPearl(1))
        XCTAssertFalse(AriaSigilGeometry.ringIsPearl(2))
        XCTAssertLessThan(AriaSigilGeometry.waveformHz, 4.0)
        XCTAssertLessThan(AriaSigilGeometry.metalRippleHz, 5.0)
    }

    func testLiquidEllipseFreezesWithReduceMotion() {
        let a = AriaSigilGeometry.liquidEllipse(
            index: 1, time: 1, state: .speaking, amplitude: 0.9, reduceMotion: true
        )
        let b = AriaSigilGeometry.liquidEllipse(
            index: 1, time: 40, state: .speaking, amplitude: 0.9, reduceMotion: true
        )
        let base = AriaSigilGeometry.ellipse(
            index: 1, time: 1, state: .speaking, reduceMotion: true
        )
        XCTAssertEqual(a.rx, b.rx, accuracy: 0.0001)
        XCTAssertEqual(a.ry, b.ry, accuracy: 0.0001)
        XCTAssertEqual(a.rotation, b.rotation, accuracy: 0.0001)
        XCTAssertEqual(a.rx, base.rx, accuracy: 0.0001)
        XCTAssertEqual(a.ry, base.ry, accuracy: 0.0001)
    }

    func testLiquidEllipseAndOrbWaveWhenSpeaking() {
        let a = AriaSigilGeometry.liquidEllipse(
            index: 1, time: 0.2, state: .speaking, amplitude: 0.95, reduceMotion: false
        )
        let b = AriaSigilGeometry.liquidEllipse(
            index: 1, time: 0.55, state: .speaking, amplitude: 0.95, reduceMotion: false
        )
        XCTAssertFalse(
            abs(a.rx - b.rx) < 0.00001
                && abs(a.ry - b.ry) < 0.00001
                && abs(a.rotation - b.rotation) < 0.00001
        )
        let coreA = AriaSigilGeometry.orbCore(
            time: 0.2, state: .speaking, amplitude: 0.95, reduceMotion: false
        )
        let coreB = AriaSigilGeometry.orbCore(
            time: 0.55, state: .speaking, amplitude: 0.95, reduceMotion: false
        )
        XCTAssertFalse(abs(coreA.sx - coreB.sx) < 0.00001 && abs(coreA.sy - coreB.sy) < 0.00001)
        XCTAssertGreaterThan(coreA.ripple, 0.2)
        let still = AriaSigilGeometry.orbCore(
            time: 99, state: .speaking, amplitude: 0.95, reduceMotion: true
        )
        XCTAssertEqual(still.sx, 1, accuracy: 0.0001)
        XCTAssertEqual(still.sy, 1, accuracy: 0.0001)
    }

    func testSpeakingDriveIsStrongerThanIdle() {
        XCTAssertGreaterThan(
            AriaSigilGeometry.waveformDrive(state: .speaking, amplitude: 0.8),
            AriaSigilGeometry.waveformDrive(state: .idle, amplitude: 0.8)
        )
        XCTAssertGreaterThan(
            AriaSigilGeometry.waveformDrive(state: .listening, amplitude: 0.8),
            AriaSigilGeometry.waveformDrive(state: .idle, amplitude: 0.8)
        )
    }

    func testPlanetaryOrbitsDifferByRing() {
        XCTAssertEqual(AriaSigilGeometry.idleOrbitHz.count, 3)
        XCTAssertEqual(AriaSigilGeometry.speakingOrbitHz.count, 3)
        // Inner planet is fastest; middle is retrograde.
        XCTAssertGreaterThan(abs(AriaSigilGeometry.idleOrbitHz[0]), abs(AriaSigilGeometry.idleOrbitHz[2]))
        XCTAssertLessThan(AriaSigilGeometry.idleOrbitHz[1], 0)
        let a = AriaSigilGeometry.ellipse(index: 0, time: 1.0, state: .idle, reduceMotion: false)
        let b = AriaSigilGeometry.ellipse(index: 1, time: 1.0, state: .idle, reduceMotion: false)
        XCTAssertNotEqual(a.rotation, b.rotation, accuracy: 0.0001)
    }

    func testWhiteOrbNestsInsideInnermostRing() {
        XCTAssertEqual(AriaSigilGeometry.orbHueHex, "FFFFFF")
        XCTAssertEqual(AriaSigilGeometry.orbNest, 0.88, accuracy: 0.0001)
        let heroInner = AriaSigilGeometry.ellipse(index: 0, time: 0, state: .idle, reduceMotion: true)
        let heroOrb = AriaSigilGeometry.orbCoreRadius(size: AriaSigilGeometry.heroMinimumSize)
        XCTAssertLessThan(Double(heroOrb), (heroInner.ry / 2) * Double(AriaSigilGeometry.heroMinimumSize))
        let compactInner = AriaSigilGeometry.ellipse(index: 1, time: 0, state: .idle, reduceMotion: true)
        let compactOrb = AriaSigilGeometry.orbCoreRadius(size: AriaSigilGeometry.compactRecommend)
        XCTAssertLessThan(Double(compactOrb), (compactInner.ry / 2) * Double(AriaSigilGeometry.compactRecommend))
        XCTAssertGreaterThan(compactOrb, 0)
    }

    func testPhoneIdleNestTicksSlowerThanPaintCeiling() {
        XCTAssertGreaterThanOrEqual(AuroraOrbView.idleTickHz, 4)
        XCTAssertLessThanOrEqual(AuroraOrbView.idleTickHz, 6)
        XCTAssertEqual(AuroraOrbView.idleTickInterval, 1.0 / AuroraOrbView.idleTickHz, accuracy: 0.0001)
        XCTAssertLessThan(AuroraOrbView.idleTickHz, AriaNestGeometry.tickHz)
        XCTAssertEqual(AriaNestGeometry.tickHz, 12, accuracy: 0.0001)
    }

    func testWatchCompanionSyncStaysQuietWhenPhoneShouldNotTalk() {
        let now = Date()
        XCTAssertFalse(
            WatchCompanionSyncPolicy.shouldPush(
                force: true,
                lastSync: nil,
                now: now,
                mayTalkToWatch: false
            )
        )
        XCTAssertTrue(
            WatchCompanionSyncPolicy.shouldPush(
                force: false,
                lastSync: nil,
                now: now,
                mayTalkToWatch: true
            )
        )
        XCTAssertFalse(
            WatchCompanionSyncPolicy.shouldPush(
                force: false,
                lastSync: now,
                now: now.addingTimeInterval(2),
                mayTalkToWatch: true
            )
        )
        XCTAssertTrue(
            WatchCompanionSyncPolicy.shouldPush(
                force: true,
                lastSync: now,
                now: now.addingTimeInterval(2),
                mayTalkToWatch: true
            )
        )
        XCTAssertTrue(
            WatchCompanionSyncPolicy.shouldPush(
                force: false,
                lastSync: now,
                now: now.addingTimeInterval(WatchCompanionSyncPolicy.coalesceSeconds),
                mayTalkToWatch: true
            )
        )
        XCTAssertGreaterThanOrEqual(WatchCompanionSyncPolicy.coalesceSeconds, 5)
        XCTAssertLessThanOrEqual(WatchCompanionSyncPolicy.coalesceSeconds, 10)
    }
}
