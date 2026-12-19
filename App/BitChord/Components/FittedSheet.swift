import SwiftUI

/// A sheet that fits its content height (kept from the removed Listen Together sheets,
/// which other sheets also used).
struct FittedSheet: ViewModifier {
    @State private var height: CGFloat = 320

    func body(content: Content) -> some View {
        ScrollView(.vertical) {
            content
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.automatic)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
    }
}

extension View {
    func fittedSheet() -> some View { modifier(FittedSheet()) }
}
