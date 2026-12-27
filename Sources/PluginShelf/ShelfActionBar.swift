import SwiftUI

extension View {
    func shelfActionBar() -> some View {
        environment(\.shelfSharesSurface, true)
            .padding(.leading, 16)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .frame(minHeight: 46)
            .modifier(ShelfActionSurface())
    }
}

private struct ShelfActionSurface: ViewModifier {
    @Environment(\.shelfColors) private var colors
    private let shape = RoundedRectangle(cornerRadius: 23, style: .continuous)

    @ViewBuilder func body(content: Content) -> some View {
        #if canImport(SwiftUI, _version: 7.0)
        if #available(macOS 26, *) {
            content
                .background { if colors.solidChrome { solid } }
                .glassEffect(colors.solidChrome ? .identity : .regular.tint(colors.glassTint), in: shape)
        } else {
            content.background { solid }
        }
        #else
        content.background { solid }
        #endif
    }

    private var solid: some View {
        shape.fill(colors.container)
            .overlay(shape.strokeBorder(colors.controlOutline, lineWidth: colors.controlBorderWidth))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
