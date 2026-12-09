import XCTest
@testable import ForgeCore

/// Locks `shared/design-tokens.json` to ForgeCore tokens: Home palette,
/// named type scale, event-only motion, 44 pt taps, copy voice.
final class ForgeDesignTokensTests: XCTestCase {

    private struct File: Decodable {
        struct Spacing: Decodable {
            let xxs: Double
            let xs: Double
            let sm: Double
            let md: Double
            let lg: Double
            let xl: Double
            let xxl: Double
            let xxxl: Double
        }

        struct Radius: Decodable {
            let xs: Double
            let sm: Double
            let md: Double
            let lg: Double
            let xl: Double
            let xxl: Double
            let pill: Double
        }

        struct Icon: Decodable {
            let xxs: Double
            let xs: Double
            let sm: Double
            let md: Double
            let lg: Double
            let xl: Double
        }

        struct TypeFile: Decodable {
            struct Role: Decodable {
                let family: String
                let size: Double
                let weight: String
                let textStyle: String
                let tracking: Double
                let lineHeight: Double
                let tabular: Bool
                let compactSize: Double
                let compactWeight: String
            }

            struct Extra: Decodable {
                let family: String
                let size: Double
                let weight: String
                let textStyle: String
                let tabular: Bool
                let tracking: Double
                let compactSize: Double?
                let compactWeight: String?
            }

            let displayFamily: String
            let bodyFamily: String
            let metricFamily: String
            let roles: [String: Role]
            let extras: [String: Extra]
        }

        struct Motion: Decodable {
            struct Spring: Decodable {
                let response: Double
                let damping: Double
            }

            let eventOnly: Bool
            let liveGlowDefault: Bool
            let respectReduceMotion: Bool
            let maxTickHz: Double
            let curve: String
            let snappy: Spring
            let smooth: Spring
            let gentle: Spring
            let sweepSeconds: Double
        }

        struct UX: Decodable {
            let minTap: Double
            let iconSize: Double
            let disabledOpacity: Double
            let onePrimaryCTA: Bool
            let permissionSkip: String
            let darkAppearance: String
            let haptics: [String: String]
        }

        struct Copy: Decodable {
            let voice: String
            let ariaRole: String
            let neverExpandARIA: Bool
            let bannedPhrases: [String]
        }

        let kind: String
        let surface: String
        let mixLock: String
        let color: [String: String]
        let spacing: Spacing
        let radius: Radius
        let icon: Icon
        let type: TypeFile
        let motion: Motion
        let ux: UX
        let copy: Copy
    }

    private static func loadFile() throws -> File {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("shared")
            .appendingPathComponent("design-tokens.json")
        return try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
    }

    func testFileMatchesSwiftTokens() throws {
        let file = try Self.loadFile()
        XCTAssertEqual(file.kind, ForgeDesignTokens.kind)
        XCTAssertEqual(file.surface, ForgeDesignTokens.surface)
        XCTAssertEqual(file.mixLock, ForgeDesignTokens.mixLock)
        // Every color, both directions: a token added to one side only fails.
        XCTAssertEqual(file.color, ForgeDesignTokens.ColorHex.all)
        XCTAssertEqual(file.color["miss"], HomeReadinessTokens.missHex)
        XCTAssertNotEqual(file.color["miss"], file.color["alert"])
        XCTAssertEqual(file.spacing.xxs, ForgeDesignTokens.Spacing.xxs)
        XCTAssertEqual(file.spacing.xs, ForgeDesignTokens.Spacing.xs)
        XCTAssertEqual(file.spacing.lg, ForgeDesignTokens.Spacing.lg)
        XCTAssertEqual(file.spacing.xxxl, ForgeDesignTokens.Spacing.xxxl)
        XCTAssertEqual(file.radius.xl, ForgeDesignTokens.Radius.xl)
        XCTAssertEqual(CGFloat(file.spacing.lg), ForgeDS.Spacing.lg)
        XCTAssertEqual(CGFloat(file.radius.xl), ForgeDS.Radius.xl)
        XCTAssertEqual(CGFloat(file.spacing.xxs), ForgeDS.Spacing.xxs)
    }

    func testIconScale() throws {
        let file = try Self.loadFile()
        XCTAssertEqual(file.icon.xxs, ForgeDesignTokens.Icon.xxs)
        XCTAssertEqual(file.icon.xs, ForgeDesignTokens.Icon.xs)
        XCTAssertEqual(file.icon.sm, ForgeDesignTokens.Icon.sm)
        XCTAssertEqual(file.icon.md, ForgeDesignTokens.Icon.md)
        XCTAssertEqual(file.icon.lg, ForgeDesignTokens.Icon.lg)
        XCTAssertEqual(file.icon.xl, ForgeDesignTokens.Icon.xl)
        XCTAssertEqual(file.icon.md, file.ux.iconSize, "ux.iconSize is the md icon")
        XCTAssertEqual(ForgeDS.Icon.md, ForgeDS.iconSize)
        let steps = [file.icon.xxs, file.icon.xs, file.icon.sm, file.icon.md, file.icon.lg, file.icon.xl]
        XCTAssertEqual(steps, steps.sorted(), "icon steps ascend")
    }

    func testPaletteReadsEveryTokenColor() {
        // The Color statics are built from these hex strings; a palette entry
        // that is not a token would show up here as a literal.
        XCTAssertEqual(ForgeDesignTokens.ColorHex.paper, "F7F4F0")
        XCTAssertEqual(ForgeDesignTokens.ColorHex.ink, "0A0A0A")
        XCTAssertEqual(ForgeDesignTokens.ColorHex.background, "09090B")
        let source = try? String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Sources/ForgeCore/DesignSystem/ForgePalette.swift"),
            encoding: .utf8
        )
        let palette = try? XCTUnwrap(source)
        XCTAssertNotNil(palette)
        XCTAssertFalse(
            palette?.contains("forgeHex: \"") ?? true,
            "ForgePalette builds every color from ForgeDesignTokens.ColorHex, never a literal"
        )
    }

    func testNamedTypeScale() throws {
        let file = try Self.loadFile()
        let names = ForgeDesignTokens.TypeRole.allCases.map(\.rawValue)
        XCTAssertEqual(names, ["display", "title", "headline", "body", "caption", "metric"])
        for role in ForgeDesignTokens.TypeRole.allCases {
            let json = file.type.roles[role.rawValue]
            XCTAssertEqual(json?.family, role.family, role.rawValue)
            XCTAssertEqual(json?.size ?? -99, role.size, accuracy: 0.0001, role.rawValue)
            XCTAssertEqual(json?.weight, role.weight, role.rawValue)
            XCTAssertEqual(json?.textStyle, role.textStyle, role.rawValue)
            XCTAssertEqual(json?.compactWeight, role.compactWeight, role.rawValue)
            XCTAssertEqual(json?.tracking ?? -99, role.tracking, accuracy: 0.0001)
            XCTAssertEqual(json?.lineHeight ?? -99, role.lineHeight, accuracy: 0.0001)
            XCTAssertEqual(json?.tabular, role.tabular)
            XCTAssertEqual(json?.compactSize ?? -99, role.compactSize, accuracy: 0.0001)
        }
        XCTAssertEqual(Set(file.type.roles.keys), Set(names))
        XCTAssertEqual(Set(file.type.extras.keys), Set(ForgeDesignTokens.TypeExtra.allCases.map(\.rawValue)))
        for extra in ForgeDesignTokens.TypeExtra.allCases {
            let json = file.type.extras[extra.rawValue]
            XCTAssertEqual(json?.family, extra.family, extra.rawValue)
            XCTAssertEqual(json?.size ?? -99, extra.size, accuracy: 0.0001, extra.rawValue)
            XCTAssertEqual(json?.weight, extra.weight, extra.rawValue)
            XCTAssertEqual(json?.textStyle, extra.textStyle, extra.rawValue)
            XCTAssertEqual(json?.tabular, extra.tabular, extra.rawValue)
            XCTAssertEqual(json?.tracking ?? -99, extra.tracking, accuracy: 0.0001, extra.rawValue)
            XCTAssertEqual(json?.compactSize, extra.compactSize, extra.rawValue)
            XCTAssertEqual(json?.compactWeight, extra.compactWeight, extra.rawValue)
        }
        // The serif ships one weight; a role that asks for another would
        // silently render regular.
        for role in ForgeDesignTokens.TypeRole.allCases where role.family == "serif" {
            XCTAssertEqual(role.weight, "regular", role.rawValue)
        }
        for extra in ForgeDesignTokens.TypeExtra.allCases where extra.family == "serif" {
            XCTAssertEqual(extra.weight, "regular", extra.rawValue)
        }
        XCTAssertEqual(ForgeType.weight(named: "light"), .light)
        XCTAssertEqual(ForgeType.weight(named: "regular"), .regular)
        XCTAssertEqual(ForgeType.weight(named: "semibold"), .semibold)
        XCTAssertEqual(ForgeType.textStyle(named: "title2"), .title2)
        XCTAssertEqual(ForgeType.textStyle(named: "body"), .body)
        XCTAssertEqual(ForgeType.textStyle(named: "caption2"), .caption2)
        // Unknown names fall through to regular / body. A typo would match
        // on both sides of the JSON check and still render the fallback.
        let recognizedWeights: Set<String> = ["light", "regular", "medium", "semibold", "bold"]
        let recognizedStyles: Set<String> = [
            "largeTitle", "title", "title2", "title3", "headline", "subheadline",
            "body", "callout", "footnote", "caption", "caption2",
        ]
        for role in ForgeDesignTokens.TypeRole.allCases {
            XCTAssertTrue(recognizedWeights.contains(role.weight), role.rawValue)
            XCTAssertTrue(recognizedStyles.contains(role.textStyle), role.rawValue)
            XCTAssertTrue(recognizedWeights.contains(role.compactWeight), role.rawValue)
        }
        for extra in ForgeDesignTokens.TypeExtra.allCases {
            XCTAssertTrue(recognizedWeights.contains(extra.weight), extra.rawValue)
            XCTAssertTrue(recognizedStyles.contains(extra.textStyle), extra.rawValue)
            if let compactWeight = extra.compactWeight {
                XCTAssertTrue(recognizedWeights.contains(compactWeight), extra.rawValue)
            }
        }
        XCTAssertTrue(ForgeDesignTokens.TypeRole.metric.tabular)
        XCTAssertFalse(ForgeDesignTokens.TypeRole.body.tabular)
        XCTAssertEqual(file.type.displayFamily, ForgeDesignTokens.displayFamily)
        XCTAssertEqual(file.type.bodyFamily, ForgeDesignTokens.bodyFamily)
        XCTAssertEqual(file.type.metricFamily, ForgeDesignTokens.metricFamily)
    }

    func testMotionIsEventOnly() throws {
        let file = try Self.loadFile()
        XCTAssertTrue(file.motion.eventOnly)
        XCTAssertFalse(file.motion.liveGlowDefault)
        XCTAssertTrue(file.motion.respectReduceMotion)
        XCTAssertLessThanOrEqual(file.motion.maxTickHz, 12)
        XCTAssertEqual(file.motion.curve, "standard")
        XCTAssertEqual(file.motion.sweepSeconds, ForgeDesignTokens.Motion.sweepSeconds, accuracy: 0.0001)
        XCTAssertEqual(file.motion.snappy.response, ForgeDesignTokens.Motion.snappyResponse, accuracy: 0.0001)
        XCTAssertEqual(file.motion.snappy.damping, ForgeDesignTokens.Motion.snappyDamping, accuracy: 0.0001)
        XCTAssertEqual(file.motion.smooth.response, ForgeDesignTokens.Motion.smoothResponse, accuracy: 0.0001)
        XCTAssertEqual(file.motion.smooth.damping, ForgeDesignTokens.Motion.smoothDamping, accuracy: 0.0001)
        XCTAssertEqual(file.motion.gentle.response, ForgeDesignTokens.Motion.gentleResponse, accuracy: 0.0001)
        XCTAssertEqual(file.motion.gentle.damping, ForgeDesignTokens.Motion.gentleDamping, accuracy: 0.0001)
        XCTAssertTrue(ForgeDesignTokens.Motion.eventOnly)
        XCTAssertEqual(HomeReadinessTokens.tickHzCeiling, file.motion.maxTickHz, accuracy: 0.0001)
        XCTAssertEqual(ForgeMotion.maxTickHz, file.motion.maxTickHz, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(ForgeMotion.maxTickHz, 12)
        XCTAssertEqual(ForgeMotion.maxTickInterval, 1.0 / ForgeMotion.maxTickHz, accuracy: 0.0001)
        XCTAssertTrue(
            ForgeMotion.isDecorativeClockPaused(reduceMotion: true, sceneActive: true, onscreen: true)
        )
        XCTAssertTrue(
            ForgeMotion.isDecorativeClockPaused(reduceMotion: false, sceneActive: false, onscreen: true)
        )
        XCTAssertTrue(
            ForgeMotion.isDecorativeClockPaused(reduceMotion: false, sceneActive: true, onscreen: false)
        )
        XCTAssertFalse(
            ForgeMotion.isDecorativeClockPaused(reduceMotion: false, sceneActive: true, onscreen: true)
        )
    }

    func testUXAndCopyVoice() throws {
        let file = try Self.loadFile()
        XCTAssertEqual(file.ux.minTap, 44)
        XCTAssertEqual(file.ux.disabledOpacity, ForgeDesignTokens.UX.disabledOpacity, accuracy: 0.0001)
        XCTAssertTrue(file.ux.onePrimaryCTA)
        XCTAssertEqual(file.ux.permissionSkip, "always-visible")
        XCTAssertEqual(file.ux.darkAppearance, "required")
        XCTAssertEqual(Set(file.ux.haptics.keys), Set(ForgeHaptic.allCases.map(\.rawValue)))
        for haptic in ForgeHaptic.allCases {
            XCTAssertEqual(file.ux.haptics[haptic.rawValue], haptic.token, haptic.rawValue)
        }
        XCTAssertEqual(ForgeHaptics.strikeToken, "rigid")
        XCTAssertNotEqual(ForgeHaptic.press.token, ForgeHaptics.strikeToken)
        XCTAssertEqual(file.copy.voice, "identity-first")
        XCTAssertEqual(file.copy.ariaRole, "lifestyle coach")
        XCTAssertTrue(file.copy.neverExpandARIA)
        XCTAssertTrue(file.copy.bannedPhrases.contains("Adaptive Recovery"))
        XCTAssertTrue(file.copy.bannedPhrases.contains("recovery week"))
        XCTAssertEqual(
            ForgeDesignTokens.containsBannedPhrase("Adaptive Recovery Interactive Assistant"),
            "Adaptive Recovery"
        )
        XCTAssertNil(ForgeDesignTokens.containsBannedPhrase("Do this now"))
        for label in ReadinessBand.allCases.map(\.label) {
            XCTAssertFalse(HomeReadinessTokens.foreignBandLabels.contains(label), label)
        }
    }

    func testPaletteUsesHomeHex() {
        XCTAssertEqual(ForgeDesignTokens.ColorHex.ember, "FF4D00")
        XCTAssertEqual(ForgeDesignTokens.ColorHex.steel, "5B8DEF")
        XCTAssertEqual(ForgeDesignTokens.ColorHex.miss, HomeReadinessTokens.emberSteelHex)
    }

    func testLoadingButtonsDoNotBorrowTheDisabledPalette() throws {
        // `.disabled(isLoading)` clears `isEnabled`, so a loading primary
        // paints the disabled fill and a loading secondary fades. Taps are
        // blocked with `allowsHitTesting` instead.
        let app = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ForgeSwift")
        for name in ["ForgeNavigation.swift", "ForgeChrome.swift"] {
            let source = try String(contentsOf: app.appendingPathComponent(name), encoding: .utf8)
            XCTAssertFalse(
                source.contains(".disabled(isLoading)"),
                "\(name) dims a loading control by clearing isEnabled"
            )
            XCTAssertTrue(
                source.contains(".allowsHitTesting(!isLoading)"),
                "\(name) must ignore taps while loading"
            )
        }
    }
}
