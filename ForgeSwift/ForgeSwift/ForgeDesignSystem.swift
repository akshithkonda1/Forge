import SwiftUI
import ForgeCore

// MARK: - Forge Design System (FDS)
//
// App-side alias of `ForgeDS` / `shared/design-tokens.json`. Home is the look.

enum FDS {
    
    // MARK: - Spacing
    
    enum Spacing {
        static let xxs: CGFloat = ForgeDS.Spacing.xxs
        static let xs:  CGFloat = ForgeDS.Spacing.xs
        static let sm:  CGFloat = ForgeDS.Spacing.sm
        static let md:  CGFloat = ForgeDS.Spacing.md
        static let lg:  CGFloat = ForgeDS.Spacing.lg
        static let xl:  CGFloat = ForgeDS.Spacing.xl
        static let xxl: CGFloat = ForgeDS.Spacing.xxl
        static let xxxl: CGFloat = ForgeDS.Spacing.xxxl
    }
    
    // MARK: - Radius
    
    enum Radius {
        static let xs:   CGFloat = ForgeDS.Radius.xs
        static let sm:   CGFloat = ForgeDS.Radius.sm
        static let md:   CGFloat = ForgeDS.Radius.md
        static let lg:   CGFloat = ForgeDS.Radius.lg
        static let xl:   CGFloat = ForgeDS.Radius.xl
        static let xxl:  CGFloat = ForgeDS.Radius.xxl
        static let pill: CGFloat = ForgeDS.Radius.pill
    }

    // MARK: - Icon

    /// SF Symbol sizes: `.font(.system(size: FDS.Icon.sm, weight: .semibold))`.
    enum Icon {
        static let xxs: CGFloat = ForgeDS.Icon.xxs
        static let xs:  CGFloat = ForgeDS.Icon.xs
        static let sm:  CGFloat = ForgeDS.Icon.sm
        static let md:  CGFloat = ForgeDS.Icon.md
        static let lg:  CGFloat = ForgeDS.Icon.lg
        static let xl:  CGFloat = ForgeDS.Icon.xl
    }

    // MARK: - Type

    enum TypeScale {
        static var display: Font { ForgeType.display }
        static var title: Font { ForgeType.title }
        static var headline: Font { ForgeType.headline }
        static var body: Font { ForgeType.body }
        static var caption: Font { ForgeType.caption }
        static var metric: Font { ForgeType.metric }
        static var pageTitle: Font { ForgeType.pageTitle }
        static var heroScore: Font { ForgeType.heroScore }
        static var micro: Font { ForgeType.micro }

        /// Dynamic Type–aware tokens. Same named scale as `ForgeType`.
        enum Dynamic {
            static var pageTitle: Font { ForgeType.pageTitle }
            static var display: Font { ForgeType.display }
            static var title: Font { ForgeType.title }
            static var headline: Font { ForgeType.headline }
            static var body: Font { ForgeType.body }
            static var label: Font { ForgeType.caption }
            static var micro: Font { ForgeType.micro }
            static var metric: Font { ForgeType.metric }
            static var heroScore: Font { ForgeType.heroScore }
            static var caption: Font { ForgeType.caption }
        }
    }
    
    // MARK: - Fills
    //
    // Gradients were retired in the premium refresh. These two stay as flat
    // fills typed `LinearGradient`, for the primary button and the places that
    // pass a fill as a gradient. Each name says the color it draws.

    enum Gradient {
        static let ember = LinearGradient.flat(Color.ember)
        static let steel = LinearGradient.flat(Color.steel)
    }
}

// MARK: - View Modifiers

// ForgePress - adds press animation effect
struct ForgePressModifier: ViewModifier {
    @State private var pressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed && !reduceMotion ? 0.98 : 1.0)
            .animation(reduceMotion ? nil : ForgeMotion.snappy, value: pressed)
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in pressed = true }
                    .onEnded { _ in pressed = false }
            )
    }
}

extension View {
    func forgePress() -> some View {
        modifier(ForgePressModifier())
    }
}

// ForgeEntrance - staggered entrance animation
struct ForgeEntranceModifier: ViewModifier {
    let index: Int
    let appeared: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    func body(content: Content) -> some View {
        content
            .opacity(appeared || reduceMotion ? 1 : 0)
            .offset(y: appeared || reduceMotion ? 0 : HomeMetrics.entranceRise)
            .animation(
                reduceMotion ? nil : ForgeMotion.gentle.delay(Double(index) * 0.06),
                value: appeared
            )
    }
}

extension View {
    func forgeEntrance(index: Int, appeared: Bool) -> some View {
        modifier(ForgeEntranceModifier(index: index, appeared: appeared))
    }
}
