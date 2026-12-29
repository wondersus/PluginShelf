import AppKit
import RackCore
import SwiftUI

struct ShelfColors: Equatable {
    let dark: Bool
    let contrast: Bool
    let showBorders: Bool
    var reduceTransparency = false

    var solidChrome: Bool { reduceTransparency || contrast || showBorders }

    private func tone(_ light: UInt32, _ dark: UInt32) -> Color {
        let rgb = self.dark ? dark : light
        return Color(red: Double((rgb >> 16) & 255) / 255,
                     green: Double((rgb >> 8) & 255) / 255,
                     blue: Double(rgb & 255) / 255)
    }

    // The hosted pages and their AppKit backing layers need the same resolved tones.
    var surface: Color { tone(0xF0F6FA, 0x101A21) }
    var toolbarSurface: Color { tone(0xD1E3EE, 0x2B4555) }
    var sidebarSurface: Color { tone(0xE2EEF5, 0x1C303B) }
    var panel: Color { tone(0xFCFEFF, 0x192730) }
    var container: Color { tone(0xE4EFF5, 0x20333E) }
    var containerHigh: Color { tone(0xD9E9F1, 0x2B414D) }
    var ink: Color { tone(0x132C3A, 0xEDF6FA) }
    var muted: Color {
        contrast ? tone(0x203B4B, 0xE0F1FA) : tone(0x435C6B, 0xBDD2DE)
    }
    var outline: Color { tone(0x5B7586, 0xA3BCCB) }
    var divider: Color { contrast ? outline : tone(0xCCDEE8, 0x3B515E) }
    var controlOutline: Color { showBorders ? outline : tone(0xAEC7D6, 0x4D6776) }
    var controlBorderWidth: CGFloat { showBorders ? ShelfMetrics.accessibleBorderWidth : ShelfMetrics.borderWidth }

    var primary: Color { tone(0x005F92, 0x8AD1FF) }
    // System controls draw their own white glyphs, even in dark mode.
    var controlAccent: Color { tone(0x00699E, 0x0873A5) }
    var glassTint: Color { primary.opacity(dark ? 0.07 : 0.035) }
    var onPrimary: Color { tone(0xFFFFFF, 0x003451) }
    var primaryContainer: Color { tone(0xC5E7FA, 0x164F70) }
    var onPrimaryContainer: Color { tone(0x003552, 0xD6EFFF) }
    var secondaryContainer: Color { tone(0xFFE3AC, 0x57401B) }
    var onSecondaryContainer: Color { tone(0x603A00, 0xFFE2AA) }
    var tertiaryContainer: Color { tone(0xDAEDC6, 0x324832) }
    var onTertiaryContainer: Color { tone(0x2C4924, 0xD2EBC2) }
    var roseContainer: Color { tone(0xF5DDEA, 0x503444) }
    var onRoseContainer: Color { tone(0x60354C, 0xFFD9EA) }
    var sidebarSelection: Color { tone(0xB9E2FA, 0x195270) }
    var onSidebarSelection: Color { onPrimaryContainer }
    var rowSelection: Color { tone(0xD1EAF9, 0x214A63) }
    var onRowSelection: Color { tone(0x12394F, 0xE0F2FF) }
    var error: Color { tone(0xA02E43, 0xFFB2BE) }
    var errorContainer: Color { tone(0xFFE3E7, 0x552A3B) }
    var onErrorContainer: Color { tone(0x78273E, 0xFFD7E0) }

    var brandBacking: Color { tone(0x174759, 0x0D2834) }
    var brandMetal: Color { tone(0xE6F0F6, 0xC8DFEA) }
    var brandScreen: Color { tone(0x162A31, 0x13252C) }
    var brandPulse: Color { tone(0xFFB646, 0xFFC064) }
    var brandDial: Color { tone(0x08799D, 0x08799D) }

    func rowInk(selected: Bool, secondary: Bool = false) -> Color {
        if selected { return onRowSelection }
        return secondary ? muted : ink
    }

    func kind(_ kind: PluginKind) -> (fill: Color, ink: Color, symbol: String) {
        switch kind {
        case .effect: return (primaryContainer, onPrimaryContainer, "slider.horizontal.3")
        case .instrument: return (secondaryContainer, onSecondaryContainer, "pianokeys")
        case .midi: return (roseContainer, onRoseContainer, "music.note.list")
        case .mixed: return (roseContainer, onRoseContainer, "square.stack")
        case .unknown: return (container, muted, "waveform")
        }
    }
}

extension EnvironmentValues {
    var shelfColors: ShelfColors {
        let highContrast = colorSchemeContrast == .increased
        var showBorders = highContrast
        // The packaged build enables this with a suitable Apple SDK.
        #if SHELF_MACOS27_SDK
        if #available(macOS 27, *) { showBorders = showBorders || accessibilityShowBorders }
        #endif
        return ShelfColors(dark: colorScheme == .dark, contrast: highContrast, showBorders: showBorders,
                           reduceTransparency: accessibilityReduceTransparency)
    }
}

enum ShelfMetrics {
    static let margin: CGFloat = 22
    static let gap: CGFloat = 12
    static let cardRadius: CGFloat = 14
    static let insetRadius: CGFloat = 10
    static let inputHeight: CGFloat = 34
    static let actionHeight: CGFloat = 34
    static let compactHeight: CGFloat = 30

    static let borderWidth: CGFloat = 1
    static let accessibleBorderWidth: CGFloat = 2
    static let focusedBorderWidth: CGFloat = 2
}

private enum ShelfStateLayer {
    static func opacity(enabled: Bool, pressed: Bool, hovered: Bool) -> Double {
        guard enabled else { return 0 }
        if pressed { return 0.10 }
        return hovered ? 0.08 : 0
    }
}

struct ShelfButtonStyle: ButtonStyle {
    enum Emphasis { case filled, tonal, outlined, quiet, menu, activeMenu }
    let emphasis: Emphasis
    var compact: Bool
    var iconOnly: Bool

    init(_ emphasis: Emphasis = .tonal, compact: Bool = false, iconOnly: Bool = false) {
        self.emphasis = emphasis
        self.compact = compact
        self.iconOnly = iconOnly
    }

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, emphasis: emphasis, compact: compact, iconOnly: iconOnly)
    }

    private struct Face: View {
        @Environment(\.shelfColors) private var colors
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.shelfSharesSurface) private var sharesSurface
        @Environment(\.shelfReduceMotion) private var reduceMotion
        @State private var hovered = false
        let configuration: ButtonStyleConfiguration
        let emphasis: Emphasis
        let compact: Bool
        let iconOnly: Bool

        var body: some View {
            let height = compact ? ShelfMetrics.compactHeight : ShelfMetrics.actionHeight
            let pressed = configuration.isPressed && isEnabled
            let shape = Capsule()
            let glass = colors.usesControlGlass && !sharesSurface && emphasis != .quiet && isEnabled
            let hasBorder = colors.showBorders || emphasis == .outlined
            let highlight = ShelfStateLayer.opacity(enabled: isEnabled, pressed: pressed, hovered: hovered)
            configuration.label
                .shelfType(compact ? .label : .control)
                .foregroundStyle(isEnabled ? foreground : colors.muted.opacity(colors.contrast ? 1 : 0.7))
                .lineLimit(1)
                .padding(.horizontal, iconOnly ? 0 : compact ? 10 : 14)
                .frame(minWidth: height, minHeight: height)
                .background {
                    if glass {
                        if reduceMotion { shape.fill(foreground.opacity(highlight)) }
                    } else {
                        ZStack {
                            shape.fill(isEnabled ? background : emphasis == .quiet ? .clear : colors.containerHigh)
                            shape.fill(foreground.opacity(highlight))
                                .animation(reduceMotion ? nil : ShelfMotion.effects, value: hovered)
                            if isEnabled && hasBorder {
                                shape.strokeBorder(colors.controlOutline, lineWidth: colors.controlBorderWidth)
                            }
                        }
                        .scaleEffect(pressed && !reduceMotion ? 0.97 : 1)
                        .animation(reduceMotion ? nil : ShelfMotion.effects, value: emphasis == .activeMenu)
                        .animation(reduceMotion ? nil : pressed ? ShelfMotion.press : ShelfMotion.spatial, value: pressed)
                    }
                }
                .shelfControlGlass(glass, tint: glassTint, interactive: !reduceMotion)
                .contentShape(shape)
                .onHover { hovered = $0 }
        }

        private var glassTint: Color? {
            switch emphasis {
            case .filled: return colors.primary
            case .activeMenu: return colors.primary.opacity(0.27)
            case .tonal: return colors.primary.opacity(0.13)
            case .outlined, .menu: return colors.glassTint
            case .quiet: return nil
            }
        }

        private var foreground: Color {
            switch emphasis {
            case .filled: return colors.onPrimary
            case .tonal: return colors.primary
            case .activeMenu: return colors.onPrimaryContainer
            case .outlined, .quiet: return colors.primary
            case .menu: return colors.ink
            }
        }

        private var background: Color {
            switch emphasis {
            case .filled: return colors.primary
            case .tonal: return colors.primary.opacity(colors.dark ? 0.15 : 0.10)
            case .activeMenu: return colors.primaryContainer
            case .outlined: return colors.panel
            case .quiet: return .clear
            case .menu: return colors.ink.opacity(colors.dark ? 0.09 : 0.06)
            }
        }
    }
}

struct ShelfChoices<Value: Hashable>: View {
    @Environment(\.shelfReduceMotion) private var reduceMotion
    @Binding var selection: Value
    let label: String
    let choices: [(String, Value)]

    var body: some View {
        if #available(macOS 27, *), !reduceMotion {
            ShelfChoiceTabs(selection: $selection, label: label, choices: choices)
                .controlSize(.large)
                .fixedSize()
        } else {
            ShelfLegacyChoices(selection: $selection, label: label, choices: choices)
        }
    }
}

struct ShelfLegacyChoices<Value: Hashable>: View {
    @Environment(\.shelfColors) private var colors
    @Binding var selection: Value
    let label: String
    let choices: [(String, Value)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.1) { choice in
                let selected = choice.1 == selection
                Button {
                    selection = choice.1
                } label: {
                    Text(choice.0).fixedSize()
                }
                .buttonStyle(ShelfChoiceStyle(title: choice.0, selected: selected, dense: choices.count >= 8))
                .accessibilityLabel(choice.0)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .overlayPreferenceValue(ChoiceBounds.self) { slots in
            GeometryReader { geometry in
                ShelfChoiceSlider(slots: slots.map {
                    .init(title: $0.title, rect: geometry[$0.anchor], selected: $0.selected,
                          pressed: $0.pressed, highlight: $0.highlight)
                }) { index in
                    guard choices.indices.contains(index), choices[index].1 != selection else { return }
                    selection = choices[index].1
                }
            }
            .accessibilityHidden(true)
        }
        .padding(2)
        .background(colors.containerHigh, in: Capsule())
        .overlay {
            if colors.showBorders {
                Capsule().strokeBorder(colors.controlOutline, lineWidth: colors.controlBorderWidth)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

private struct ChoiceBounds: PreferenceKey {
    struct Slot {
        let anchor: Anchor<CGRect>
        let title: String
        let selected: Bool
        let pressed: Bool
        let highlight: Double
    }

    static var defaultValue: [Slot] { [] }

    static func reduce(value: inout [Slot], nextValue: () -> [Slot]) {
        value.append(contentsOf: nextValue())
    }
}

private struct ShelfChoiceStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.shelfReduceMotion) private var reduceMotion
    let title: String
    let selected: Bool
    let dense: Bool

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && enabled
        let highlight = ShelfStateLayer.opacity(enabled: enabled, pressed: pressed, hovered: false)
        // Keep the native text measurement and button hit areas fixed throughout the transition.
        return configuration.label
            .shelfType(.label)
            .foregroundStyle(.clear)
            .padding(.horizontal, dense ? 12 : 16)
            .frame(minWidth: ShelfMetrics.compactHeight, minHeight: ShelfMetrics.compactHeight - 4)
            .anchorPreference(key: ChoiceBounds.self, value: .bounds) {
                [.init(anchor: $0, title: title, selected: selected, pressed: pressed && !reduceMotion,
                       highlight: highlight)]
            }
            .contentShape(Rectangle())
    }
}

// Keep every format reachable when the window is too narrow to show all its segments.
struct ShelfAdaptiveChoices<Value: Hashable>: View {
    @Binding var selection: Value
    let label: String
    let choices: [(String, Value)]
    var pinned: Value?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ShelfChoices(selection: $selection, label: label, choices: choices).fixedSize()
            HStack(spacing: 6) {
                ShelfMenu(title: choices.first { $0.1 == selection }?.0 ?? label, symbol: "line.3.horizontal.decrease") {
                    ShelfMenuItem.choices(choices, selection: $selection)
                }
                .fixedSize()
                .accessibilityLabel(label)
                .accessibilityValue(choices.first { $0.1 == selection }?.0 ?? "")
                if let pinned, let title = choices.first(where: { $0.1 == pinned })?.0, selection != pinned {
                    Button(title, systemImage: "waveform") { selection = pinned }
                        .buttonStyle(ShelfButtonStyle(.quiet, compact: true)).fixedSize()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ShelfSearchField: View {
    @Environment(\.shelfColors) private var colors
    @Environment(\.shelfReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState
    @FocusState private var editing: Bool
    @State private var selection: TextSelection?
    @Binding var text: String
    let prompt: String
    let label: String
    var shortcut: String? = nil
    var focusRequest: Binding<UUID?>? = nil

    var body: some View {
        let shape = Capsule()
        let focused = editing && activeState != .inactive
        let glass = colors.usesControlGlass
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium))
                .foregroundStyle(focused ? colors.primary : colors.muted)
                .animation(reduceMotion ? nil : ShelfMotion.effects, value: focused)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            TextField("", text: $text, selection: $selection, prompt: editing ? Text(prompt) : nil)
                .textFieldStyle(.plain)
                .shelfType(.body)
                .foregroundStyle(colors.ink)
                .overlay(alignment: .leading) {
                    if text.isEmpty && !editing {
                        Text(prompt).shelfType(.body).foregroundStyle(colors.muted)
                            .lineLimit(1).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .focused($editing)
                .accessibilityLabel(label)
                .accessibilityHint(prompt)
                .onKeyPress(.escape, phases: .down) { press in
                    guard focusRequest != nil, editing, !text.isEmpty, !hasMarkedText,
                          press.modifiers.intersection([.command, .control, .option, .shift]).isEmpty else { return .ignored }
                    clearText()
                    return .handled
                }
            if shortcut != nil || !text.isEmpty {
                Group {
                    if !text.isEmpty {
                        Button(action: clearText) { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(ShelfButtonStyle(.quiet, compact: true, iconOnly: true))
                            .accessibilityLabel("清空" + label)
                    } else if let shortcut {
                        Text(shortcut)
                            .shelfType(.data, weight: .medium)
                            .foregroundStyle(colors.muted)
                            .fixedSize()
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: ShelfMetrics.compactHeight, height: ShelfMetrics.compactHeight)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: ShelfMetrics.inputHeight)
        .background(glass ? Color.clear : focused ? colors.panel : colors.container, in: shape)
        .shelfControlGlass(glass, tint: colors.glassTint)
        .overlay {
            shape.strokeBorder(focused ? colors.primary : colors.showBorders ? colors.outline : .clear,
                               lineWidth: focused ? ShelfMetrics.focusedBorderWidth : colors.controlBorderWidth)
                .animation(reduceMotion ? nil : ShelfMotion.effects, value: focused)
                .allowsHitTesting(false)
        }
        .background {
            Color.clear.contentShape(shape).onTapGesture { editing = true }.accessibilityHidden(true)
        }
        .onChange(of: focusRequest?.wrappedValue, initial: true) { _, request in
            guard request != nil else { return }
            focusRequest?.wrappedValue = nil
            guard !hasMarkedText else { return }
            editing = true
            if !text.isEmpty { selection = TextSelection(range: text.startIndex..<text.endIndex) }
        }
    }

    private var hasMarkedText: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true
    }

    private func clearText() {
        text = ""
        editing = true
    }
}

struct ShelfCard: ViewModifier {
    @Environment(\.shelfColors) private var colors
    var toned = false
    var radius: CGFloat = ShelfMetrics.cardRadius

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        content
            .background(toned ? colors.container : colors.panel, in: shape)
            .clipShape(shape)
            .overlay {
                if colors.showBorders {
                    shape.strokeBorder(colors.outline, lineWidth: colors.controlBorderWidth).allowsHitTesting(false)
                }
            }
    }
}

struct ShelfHeading: View {
    @Environment(\.shelfColors) private var colors
    let title: String
    var subtitle: String?
    var modal = false

    var body: some View {
        VStack(alignment: .leading, spacing: modal ? 7 : 3) {
            Text(title).shelfType(modal ? .sheetTitle : .heading)
                .foregroundStyle(colors.ink)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle).shelfType(.body).foregroundStyle(colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ShelfSymbol: View {
    let name: String
    let fill: Color
    let ink: Color
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: name)
            .font(.system(size: size * 0.43, weight: .medium))
            .foregroundStyle(ink)
            .frame(width: size, height: size)
            .background(fill, in: RoundedRectangle(cornerRadius: size * 0.33))
            .accessibilityHidden(true)
    }
}

struct ShelfMark: View {
    @Environment(\.shelfColors) private var colors

    var body: some View {
        HStack(spacing: 3) {
            HStack(spacing: 1) {
                ForEach([4, 7, 10, 6, 3], id: \.self) { height in
                    Capsule().fill(colors.brandPulse).frame(width: 1.5, height: CGFloat(height))
                }
            }
                .frame(width: 16, height: 13)
                .background(colors.brandScreen, in: RoundedRectangle(cornerRadius: 3))
            Circle().fill(colors.brandDial).frame(width: 5, height: 5)
        }
        .frame(width: 29, height: 18)
        .background(colors.brandMetal, in: RoundedRectangle(cornerRadius: 5))
        .frame(width: 34, height: 34)
        .background(colors.brandBacking, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
    }
}

struct ShelfBadge: View {
    let title: String
    let fill: Color
    let ink: Color

    var body: some View {
        Text(title).shelfType(.label)
            .foregroundStyle(ink)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(fill, in: RoundedRectangle(cornerRadius: 8))
    }
}

struct ShelfEmptyState: View {
    @Environment(\.shelfColors) private var colors
    let title: String
    let symbol: String
    var description: String? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: description == nil ? 30 : 36, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(colors.muted)
                .accessibilityHidden(true)
            Text(title).shelfType(.title).foregroundStyle(colors.ink)
            if let description {
                Text(description).shelfType(.body).foregroundStyle(colors.muted)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct ShelfSheet<Content: View>: View {
    @Environment(\.shelfColors) private var colors
    let title: String
    var subtitle: String?
    var onClose: (() -> Void)? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let onClose {
                HStack(alignment: .top, spacing: ShelfMetrics.gap) {
                    ShelfHeading(title: title, subtitle: subtitle, modal: true)
                    Button("关闭", systemImage: "xmark", action: onClose)
                        .labelStyle(.iconOnly)
                        .shelfDialogButton()
                        .buttonBorderShape(.circle)
                        .frame(width: ShelfMetrics.compactHeight, height: ShelfMetrics.compactHeight)
                        .keyboardShortcut(.cancelAction)
                        .help("关闭窗口")
                }
            } else {
                ShelfHeading(title: title, subtitle: subtitle, modal: true)
            }
            content()
        }
        .padding(ShelfMetrics.margin)
        .background(colors.surface)
        .shelfType(.body)
        .tint(colors.controlAccent)
    }
}

extension View {
    func shelfList(toned: Bool = false) -> some View {
        listStyle(.inset)
            .scrollContentBackground(.hidden)
            .modifier(ShelfCard(toned: toned))
    }
}
