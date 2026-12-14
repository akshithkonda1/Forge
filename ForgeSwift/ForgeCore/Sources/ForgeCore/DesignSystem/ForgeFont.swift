import SwiftUI
import CoreText
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

// MARK: - Forge typefaces
//
// Forge draws San Francisco, Apple's system face (SF Pro Text / SF Pro
// Display, picked by size). `usesSystemFace` routes every `sans` and `serif`
// call to it, so the 240 call sites keep their roles and Dynamic Type scaling.
// Display roles that were set in Instrument Serif become SF semibold at 80% of
// the old size, because the serif was drawn ~25% large for its small x-height.
// The web pages use the same stack with Segoe UI as the Windows fallback.
//
// The bundled faces below still ship and register, so turning
// `usesSystemFace` off restores them exactly.
//
// Two families, both SIL Open Font License 1.1, shipped from ForgeSwift/Fonts
// (licenses beside the files) and copied into the phone app, Watch, widget and
// iMessage/Share extension bundles by the Xcode project, so every process
// resolves the same faces:
//
//   • Geist (Vercel) — the UI and numbers face. A tight, engineered grotesk
//     with true tabular figures, so metrics read like an instrument.
//     Geist's *default* figures are proportional; tabular digits are an
//     opt-in feature (`tnum`), so every metric role applies
//     `.monospacedDigit()`. Plain `sans` body text keeps proportional
//     digits on purpose — add `.monospacedDigit()` for any counting or
//     animating number, or its width will jitter as the value changes.
//   • Instrument Serif — display only (greeting, page titles, ARIA's voice).
//     One editorial note so the app reads calm and considered, not "AI app".
//
// Registration is lazy and process-scoped (CoreText), triggered by the first
// font request, so no target needs a UIAppFonts entry or launch hook. If a
// face is ever missing, `Font.custom` falls back to the system font: text
// still renders, it just loses the brand face.
//
// Dynamic Type: pass `relativeTo:` (or use a `TextStyle` overload) and the
// face scales with the user's text size. Omit it to keep a fixed size — that
// is the exact behaviour of the `.system(size:)` calls this layer replaced.

public enum ForgeFont {

    public enum Face: String, CaseIterable, Sendable {
        case light = "Geist-Light"
        case regular = "Geist-Regular"
        case medium = "Geist-Medium"
        case semibold = "Geist-SemiBold"
        case bold = "Geist-Bold"
        case serif = "InstrumentSerif-Regular"
        case serifItalic = "InstrumentSerif-Italic"
    }

    public static let sansFamily = "Geist"
    public static let serifFamily = "Instrument Serif"

    /// True: San Francisco everywhere. False: the bundled Geist and Instrument Serif.
    public static let usesSystemFace = true

    /// SF size for a role that was set in Instrument Serif.
    public static let displayScale: CGFloat = 0.8

    // MARK: System face (San Francisco)

    /// San Francisco at `size`. With `relativeTo` it scales with Dynamic Type.
    /// System fonts follow Bold Text on their own, so no face stepping here.
    public static func system(
        _ size: CGFloat,
        weight: Font.Weight = .regular,
        relativeTo style: Font.TextStyle? = nil
    ) -> Font {
        guard let style else { return .system(size: size, weight: weight) }
        // At the style's own size, the text style itself scales live.
        if size == defaultSize(for: style) {
            return .system(style, design: .default, weight: weight)
        }
        #if canImport(UIKit) && !os(watchOS)
        return .system(size: scaledSize(size, relativeTo: style), weight: weight)
        #else
        return .system(style, design: .default, weight: weight)
        #endif
    }

    #if canImport(UIKit) && !os(watchOS)
    /// `size` at the user's current text size, scaled the way `style` scales.
    public static func scaledSize(_ size: CGFloat, relativeTo style: Font.TextStyle) -> CGFloat {
        UIFontMetrics(forTextStyle: uiTextStyle(style)).scaledValue(for: size)
    }

    static func uiTextStyle(_ style: Font.TextStyle) -> UIFont.TextStyle {
        switch style {
        case .largeTitle: return .largeTitle
        case .title: return .title1
        case .title2: return .title2
        case .title3: return .title3
        case .headline: return .headline
        case .body: return .body
        case .callout: return .callout
        case .subheadline: return .subheadline
        case .footnote: return .footnote
        case .caption: return .caption1
        case .caption2: return .caption2
        default: return .body
        }
    }
    #endif

    // MARK: Registration

    private static let didRegister: Bool = {
        registerBundledFonts()
        return true
    }()

    /// Safe to call any number of times; registers once per process.
    @discardableResult
    public static func registerIfNeeded() -> Bool {
        didRegister
    }

    private static func registerBundledFonts() {
        // Fonts are copied into each host bundle (not a package resource
        // bundle, which Xcode would have to code-sign as its own target).
        let bundle = Bundle.main
        for face in Face.allCases {
            let url = bundle.url(forResource: face.rawValue, withExtension: "ttf")
                ?? bundle.url(forResource: face.rawValue, withExtension: "ttf", subdirectory: "Fonts")
            guard let url else { continue }
            // Returns false (kCTFontManagerErrorAlreadyRegistered) on a second
            // registration in the same process; that is harmless.
            _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    // MARK: Faces

    /// Static Geist face for a SwiftUI weight. Heavier-than-bold maps to Bold,
    /// lighter-than-light maps to Light (only these five weights ship).
    public static func face(for weight: Font.Weight) -> Face {
        if weight == .ultraLight || weight == .thin || weight == .light { return .light }
        if weight == .medium { return .medium }
        if weight == .semibold { return .semibold }
        if weight == .bold || weight == .heavy || weight == .black { return .bold }
        return .regular
    }

    // MARK: Bold Text

    /// The system's Bold Text setting. System fonts follow it on their own;
    /// `Font.custom` does not, so Geist would stay regular without this.
    public static var boldTextEnabled: Bool {
        #if canImport(UIKit) && !os(watchOS)
        return UIAccessibility.isBoldTextEnabled
        #else
        return false
        #endif
    }

    /// The face for `weight`, one step heavier under Bold Text, the way system
    /// fonts respond: light → medium, regular → semibold, medium and up → bold.
    public static func face(for weight: Font.Weight, boldText: Bool) -> Face {
        let base = face(for: weight)
        guard boldText else { return base }
        switch base {
        case .light: return .medium
        case .regular: return .semibold
        case .medium, .semibold, .bold: return .bold
        case .serif, .serifItalic: return base
        }
    }

    /// Default point size of each text style at the standard (Large) setting.
    public static func defaultSize(for style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: return 34
        case .title: return 28
        case .title2: return 22
        case .title3: return 20
        case .headline: return 17
        case .body: return 17
        case .callout: return 16
        case .subheadline: return 15
        case .footnote: return 13
        case .caption: return 12
        case .caption2: return 11
        default: return 17
        }
    }

    // MARK: Sans (Geist)

    /// Geist at `size`. With `relativeTo` it scales with Dynamic Type; without,
    /// it is fixed (a drop-in for `.system(size:weight:)`).
    public static func sans(
        _ size: CGFloat,
        weight: Font.Weight = .regular,
        relativeTo style: Font.TextStyle? = nil
    ) -> Font {
        if usesSystemFace { return system(size, weight: weight, relativeTo: style) }
        registerIfNeeded()
        let name = face(for: weight, boldText: boldTextEnabled).rawValue
        if let style {
            return .custom(name, size: size, relativeTo: style)
        }
        return .custom(name, fixedSize: size)
    }

    /// Geist sized and scaled like a system text style (drop-in for
    /// `.system(.headline)` / `.font(.caption)`).
    public static func sans(_ style: Font.TextStyle, weight: Font.Weight = .regular) -> Font {
        sans(defaultSize(for: style), weight: weight, relativeTo: style)
    }

    // MARK: Serif (Instrument Serif — display only)

    /// Instrument Serif ships one weight; keep it for large display text.
    public static func serif(
        _ size: CGFloat,
        italic: Bool = false,
        relativeTo style: Font.TextStyle? = nil
    ) -> Font {
        if usesSystemFace {
            let display = system((size * displayScale).rounded(), weight: .semibold, relativeTo: style)
            return italic ? display.italic() : display
        }
        registerIfNeeded()
        let name = (italic ? Face.serifItalic : Face.serif).rawValue
        if let style {
            return .custom(name, size: size, relativeTo: style)
        }
        return .custom(name, fixedSize: size)
    }

    public static func serif(_ style: Font.TextStyle, italic: Bool = false) -> Font {
        // The serif's x-height is small; set it ~25% larger than the style's
        // system size so it optically matches the sans around it.
        serif((defaultSize(for: style) * 1.25).rounded(), italic: italic, relativeTo: style)
    }
}
