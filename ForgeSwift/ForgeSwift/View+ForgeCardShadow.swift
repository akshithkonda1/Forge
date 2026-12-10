import SwiftUI

// The card surface itself lives in `ForgeChrome.forgeContentCard`; there is
// no second card primitive.
extension View {
    /// Compact section eyebrow used on Home / Sleep / Profile headers.
    func forgeSectionLabel() -> some View {
        self
            .font(FDS.TypeScale.Dynamic.label)
            .foregroundStyle(Color.textTertiary)
            .tracking(1.4)
            .textCase(.uppercase)
    }
}
