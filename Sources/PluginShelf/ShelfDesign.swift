import AppKit
import RackCore
import SwiftUI

struct ShelfColors: Equatable {
    let dark: Bool
    let contrast: Bool
    let showBorders: Bool

    private func tone(_ light: UInt32, _ dark: UInt32) -> Color {
        let rgb = self.dark ? dark : light
        return Color(red: Double((rgb >> 16) & 255) / 255,
                     green: Double((rgb >> 8) & 255) / 255,
                     blue: Double(rgb & 255) / 255)
    }

    var surface: Color { tone(0xF1F6F6, 0x10181F) }
    var panel: Color { tone(0xFCFDFB, 0x19252E) }
    var container: Color { tone(0xE6EFF0, 0x20313B) }
    var containerHigh: Color { tone(0xDFEBED, 0x293C48) }
    var ink: Color { tone(0x152D35, 0xF5F1E9) }
    var muted: Color {
        contrast ? tone(0x233F46, 0xE0F1F3) : tone(0x3C565E, 0xC2D6DA)
    }
    var outline: Color { tone(0x59777F, 0xA3BCC2) }
    var divider: Color { contrast ? outline : tone(0xCCDCDD, 0x3B515D) }
    var controlOutline: Color { showBorders ? outline : tone(0xB8CCCF, 0x4A6572) }
    var controlBorderWidth: CGFloat { showBorders ? ShelfMetrics.accessibleBorderWidth : ShelfMetrics.borderWidth }

    // The light palette uses cyan for action, and the dark palette uses amber.
    var primary: Color { tone(0x006477, 0xFFBE70) }
    var onPrimary: Color { tone(0xFFFFFF, 0x402400) }
    var primaryContainer: Color { tone(0xA9E5EE, 0x55351D) }
    var onPrimaryContainer: Color { tone(0x073841, 0xFFE1B6) }
    var secondaryContainer: Color { tone(0xFFE2AC, 0x184854) }
    var onSecondaryContainer: Color { tone(0x593300, 0xC4F4FA) }
    var tertiaryContainer: Color { tone(0xDCEECE, 0x2C4537) }
    var onTertiaryContainer: Color { tone(0x2C4924, 0xD2EBC2) }
    var roseContainer: Color { tone(0xF1D6E8, 0x4B3049) }
    var onRoseContainer: Color { tone(0x57334C, 0xF7D0E8) }
    var sidebarSelection: Color { dark ? primaryContainer : secondaryContainer }
    var onSidebarSelection: Color { dark ? onPrimaryContainer : onSecondaryContainer }
    var rowSelection: Color { tone(0xCCE9DC, 0x214D43) }
    var onRowSelection: Color { tone(0x163B36, 0xDDF6EB) }
    var error: Color { tone(0x992E46, 0xFFAFBE) }
    var onError: Color { tone(0xFFFFFF, 0x560B29) }
    var errorContainer: Color { tone(0xFFE3E7, 0x552A3B) }
    var onErrorContainer: Color { tone(0x78273E, 0xFFD7E0) }

    var brandBacking: Color { tone(0x174759, 0x0D2834) }
    var brandMetal: Color { tone(0xE6E9E4, 0xCAD5D5) }
    var brandScreen: Color { tone(0x162A31, 0x13252C) }
    var brandPulse: Color { tone(0xFDAA00, 0xFFC064) }
    var brandDial: Color { tone(0x08798D, 0x08798D) }

    func rowInk(selected: Bool, secondary: Bool = false) -> Color {
        if selected { return onRowSelection }
        return secondary ? muted : ink
    }

    func kind(_ kind: PluginKind) -> (fill: Color, ink: Color, symbol: String) {
        switch kind {
        case .effect:
            return dark ? (secondaryContainer, onSecondaryContainer, "slider.horizontal.3")
                        : (primaryContainer, onPrimaryContainer, "slider.horizontal.3")
        case .instrument:
            return dark ? (primaryContainer, onPrimaryContainer, "pianokeys")
                        : (secondaryContainer, onSecondaryContainer, "pianokeys")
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
        return ShelfColors(dark: colorScheme == .dark, contrast: highContrast, showBorders: showBorders)
    }
}

enum ShelfMetrics {
    static let margin: CGFloat = 22
    static let gap: CGFloat = 12
    static let cardRadius: CGFloat = 17
    static let insetRadius: CGFloat = 12
    static let inputHeight: CGFloat = 42
    static let actionHeight: CGFloat = 38
    static let compactHeight: CGFloat = 34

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
    enum Emphasis { case filled, tonal, outlined, quiet, destructive }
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
        @Environment(\.shelfReduceMotion) private var reduceMotion
        @State private var hovered = false
        let configuration: ButtonStyleConfiguration
        let emphasis: Emphasis
        let compact: Bool
        let iconOnly: Bool

        var body: some View {
            let height = compact ? ShelfMetrics.compactHeight : ShelfMetrics.actionHeight
            let pressed = configuration.isPressed && isEnabled
            let shape = RoundedRectangle(cornerRadius: pressed && !reduceMotion ? 12 : height / 2, style: .circular)
            let hasBorder = colors.showBorders || emphasis == .outlined
            let highlight = ShelfStateLayer.opacity(enabled: isEnabled, pressed: pressed, hovered: hovered)
            configuration.label
                .shelfType(compact ? .label : .control)
                .foregroundStyle(isEnabled ? foreground : colors.muted.opacity(0.64))
                .lineLimit(1)
                .padding(.horizontal, iconOnly ? 0 : compact ? 11 : 15)
                .frame(minWidth: height, minHeight: height)
                .background {
                    ZStack {
                        shape.fill(isEnabled ? background : emphasis == .quiet ? .clear : colors.containerHigh)
                        shape.fill(foreground.opacity(highlight))
                            .animation(reduceMotion ? nil : ShelfMotion.effects, value: hovered)
                        if isEnabled && hasBorder {
                            shape.strokeBorder(colors.outline, lineWidth: colors.controlBorderWidth)
                        }
                    }
                    .animation(reduceMotion ? nil : ShelfMotion.spatial, value: pressed)
                }
                .contentShape(Capsule())
                .onHover { hovered = $0 }
        }

        private var foreground: Color {
            switch emphasis {
            case .filled: return colors.onPrimary
            case .tonal: return colors.onSecondaryContainer
            case .destructive: return colors.onError
            case .outlined, .quiet: return colors.primary
            }
        }

        private var background: Color {
            switch emphasis {
            case .filled: return colors.primary
            case .tonal: return colors.secondaryContainer
            case .outlined: return colors.panel
            case .quiet: return .clear
            case .destructive: return colors.error
            }
        }
    }
}

struct ShelfChoices<Value: Hashable>: View {
    @Environment(\.shelfColors) private var colors
    @Environment(\.shelfReduceMotion) private var reduceMotion
    @Binding var selection: Value
    let label: String
    let choices: [(String, Value)]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(choices, id: \.1) { choice in
                let selected = choice.1 == selection
                Button {
                    selection = choice.1
                } label: {
                    Text(choice.0).fixedSize()
                }
                .buttonStyle(ShelfChoiceStyle(selected: selected, leading: choice.1 == choices.first?.1,
                                              trailing: choice.1 == choices.last?.1))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .anchorPreference(key: ShelfSelectionBounds.self, value: .bounds) { selected ? $0 : nil }
            }
        }
        .overlayPreferenceValue(ShelfSelectionBounds.self) { anchor in
            GeometryReader { geometry in
                if let anchor {
                    let bounds = geometry[anchor]
                    let height: CGFloat = colors.showBorders ? 3 : 2
                    Capsule().fill(colors.onRowSelection)
                        .frame(width: 13, height: height)
                        .position(x: bounds.midX, y: bounds.maxY - 3 - height / 2)
                        .animation(reduceMotion ? nil : ShelfMotion.selection, value: selection)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private struct ShelfChoiceStyle: ButtonStyle {
        let selected: Bool
        let leading: Bool
        let trailing: Bool

        func makeBody(configuration: Configuration) -> some View {
            Face(label: configuration.label, selected: selected, pressed: configuration.isPressed,
                 leading: leading, trailing: trailing)
        }

        private struct Face: View {
            @Environment(\.shelfColors) private var colors
            @Environment(\.isEnabled) private var enabled
            @Environment(\.shelfReduceMotion) private var reduceMotion
            @State private var hovered = false
            let label: ButtonStyleConfiguration.Label
            let selected: Bool
            let pressed: Bool
            let leading: Bool
            let trailing: Bool

            var body: some View {
                let shape = UnevenRoundedRectangle(topLeadingRadius: leading ? 13 : 7,
                                                   bottomLeadingRadius: leading ? 13 : 7,
                                                   bottomTrailingRadius: trailing ? 13 : 7,
                                                   topTrailingRadius: trailing ? 13 : 7)
                let ink = selected ? colors.onRowSelection : colors.muted
                let highlight = ShelfStateLayer.opacity(enabled: enabled, pressed: pressed, hovered: hovered)
                label
                    .shelfType(.label, weight: .medium)
                    .animation(reduceMotion ? nil : ShelfMotion.effects) { content in
                        content.foregroundStyle(ink)
                    }
                    .padding(.horizontal, 12)
                    .frame(minWidth: ShelfMetrics.compactHeight, minHeight: ShelfMetrics.compactHeight)
                    .background {
                        ZStack {
                            shape.fill(selected ? colors.rowSelection : colors.container)
                            shape.fill(ink.opacity(highlight))
                            shape.strokeBorder(selected ? colors.primary.opacity(0.72) : colors.controlOutline,
                                               lineWidth: colors.controlBorderWidth)
                        }
                        .animation(reduceMotion ? nil : ShelfMotion.effects, value: selected)
                        .animation(reduceMotion ? nil : ShelfMotion.effects, value: highlight)
                    }
                    .contentShape(shape)
                    .onHover { hovered = $0 }
            }
        }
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
                    Picker(label, selection: $selection) {
                        ForEach(choices, id: \.1) { choice in Text(choice.0).tag(choice.1) }
                    }.pickerStyle(.inline)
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

struct ShelfMenu<Choices: View>: View {
    @Environment(\.shelfColors) private var colors
    let title: String
    let symbol: String
    var active = false
    @ViewBuilder var choices: () -> Choices

    var body: some View {
        let shape = Capsule(style: .circular)
        Menu(content: choices) {
            Label(title, systemImage: symbol).shelfType(.label).lineLimit(1)
                .foregroundStyle(active ? colors.onRoseContainer : colors.ink)
        }
        .menuStyle(.borderlessButton)
        .controlSize(.regular)
        .shelfType(.label)
        .padding(.horizontal, 10)
        .frame(height: ShelfMetrics.compactHeight)
        .background {
            shape.fill(active ? colors.roseContainer : colors.container)
            shape.strokeBorder(colors.controlOutline, lineWidth: colors.controlBorderWidth)
        }
    }
}

struct ShelfSearchField: View {
    @Environment(\.shelfColors) private var colors
    @FocusState private var editing: Bool
    @State private var selection: TextSelection?
    @Binding var text: String
    let prompt: String
    let label: String
    var shortcut: String? = nil
    var focusRequest: Binding<UUID?>? = nil

    var body: some View {
        let shape = Capsule(style: .circular)
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium))
                .foregroundStyle(colors.muted).accessibilityHidden(true)
            TextField("", text: $text, selection: $selection, prompt: Text(prompt).foregroundStyle(colors.muted))
                .textFieldStyle(.plain)
                .shelfType(.body)
                .foregroundStyle(colors.ink)
                .focused($editing)
                .accessibilityLabel(label)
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
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: ShelfMetrics.compactHeight, height: ShelfMetrics.compactHeight)
            }
        }
        .padding(.leading, 15)
        .padding(.trailing, 7)
        .frame(height: ShelfMetrics.inputHeight)
        .background {
            shape.fill(colors.containerHigh)
            shape.strokeBorder(editing ? colors.primary : colors.outline,
                               lineWidth: editing ? ShelfMetrics.focusedBorderWidth : colors.controlBorderWidth)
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
                shape.strokeBorder(colors.divider, lineWidth: colors.controlBorderWidth).allowsHitTesting(false)
            }
    }
}

struct ShelfHeading: View {
    @Environment(\.shelfColors) private var colors
    let title: String
    var subtitle: String?
    var modal = false

    var body: some View {
        VStack(alignment: .leading, spacing: modal ? 7 : 5) {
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
            Image(systemName: "waveform")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(colors.brandPulse)
                .frame(width: 15, height: 12)
                .background(colors.brandScreen, in: RoundedRectangle(cornerRadius: 3))
            Circle().fill(colors.brandDial).frame(width: 5, height: 5)
        }
        .frame(width: 29, height: 18)
        .background(colors.brandMetal, in: RoundedRectangle(cornerRadius: 5))
        .frame(width: 38, height: 38)
        .background(colors.brandBacking, in: RoundedRectangle(cornerRadius: 12))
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
            .background(fill, in: Capsule())
    }
}

struct ShelfEmptyState: View {
    @Environment(\.shelfColors) private var colors
    let title: String
    let symbol: String
    var description: String? = nil

    var body: some View {
        VStack(spacing: 10) {
            ShelfSymbol(name: symbol, fill: colors.primaryContainer, ink: colors.onPrimaryContainer, size: 47)
            Text(title).shelfType(.title).foregroundStyle(colors.ink)
            if let description {
                Text(description).shelfType(.body).foregroundStyle(colors.muted)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(20)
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
                        .buttonStyle(ShelfButtonStyle(.quiet, compact: true, iconOnly: true))
                        .keyboardShortcut(.cancelAction)
                        .help("关闭窗口")
                }
            } else {
                ShelfHeading(title: title, subtitle: subtitle, modal: true)
            }
            content()
        }
        .padding(ShelfMetrics.margin)
        .background(colors.containerHigh)
        .shelfType(.body)
        .tint(colors.primary)
    }
}

extension View {
    func shelfList(toned: Bool = false) -> some View {
        listStyle(.inset)
            .scrollContentBackground(.hidden)
            .modifier(ShelfCard(toned: toned))
    }
}
