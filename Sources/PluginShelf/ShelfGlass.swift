import SwiftUI

extension ShelfColors {
    var usesControlGlass: Bool {
        #if canImport(SwiftUI, _version: 7.0)
        if #available(macOS 26, *) { return !solidChrome }
        #endif
        return false
    }
}

private enum SharedSurfaceKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var shelfSharesSurface: Bool {
        get { self[SharedSurfaceKey.self] }
        set { self[SharedSurfaceKey.self] = newValue }
    }
}

extension View {
    // Adjacent controls render together, but their 7–8 pt gutters stay open.
    @ViewBuilder func shelfGlassGroup() -> some View {
        #if canImport(SwiftUI, _version: 7.0)
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: 4) { self }
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ViewBuilder func shelfControlGlass(_ enabled: Bool, tint: Color? = nil, interactive: Bool = false) -> some View {
        #if canImport(SwiftUI, _version: 7.0)
        if #available(macOS 26, *) {
            glassEffect(enabled ? .regular.tint(tint).interactive(interactive) : .identity, in: Capsule())
        } else {
            self
        }
        #else
        self
        #endif
    }

    func shelfDialogButton(prominent: Bool = false) -> some View {
        modifier(ShelfDialogStyle(prominent: prominent))
    }
}

private struct ShelfDialogStyle: ViewModifier {
    @Environment(\.shelfColors) private var colors
    let prominent: Bool

    @ViewBuilder func body(content: Content) -> some View {
        #if canImport(SwiftUI, _version: 7.0)
        if #available(macOS 26, *), colors.usesControlGlass {
            Group {
                if prominent {
                    content.buttonStyle(.glassProminent)
                } else {
                    content.buttonStyle(.glass).tint(nil as Color?)
                }
            }
            // Keep the non-key window appearance without dimming enabled labels like disabled ones.
            .transformEnvironment(\.controlActiveState) { state in
                if state == .inactive { state = .active }
            }
        } else {
            standard(content)
        }
        #else
        standard(content)
        #endif
    }

    @ViewBuilder private func standard(_ content: Content) -> some View {
        if prominent {
            content.buttonStyle(.borderedProminent)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}
