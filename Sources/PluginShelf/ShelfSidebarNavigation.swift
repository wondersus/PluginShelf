import AppKit
import SwiftUI

struct ShelfSidebarNavigation: View {
    @Environment(\.shelfColors) private var colors
    @Environment(\.shelfReduceMotion) private var reduceMotion
    @FocusState private var focused: Page?
    @State private var keyboardFocus: Page?
    let selected: Page
    let navigate: (Page) -> Void

    private static let library = [Page.library, .receipts, .installers]
    private static let maintenance = [Page.vault, .snapshots]
    static let order = library + maintenance

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                group("资源库", Self.library)
                group("维护", Self.maintenance)
            }
            .backgroundPreferenceValue(SidebarRowBounds.self) { anchor in
                GeometryReader { geometry in
                    SidebarHighlight(page: selected, bounds: anchor.map { geometry[$0] },
                                     canvasSize: geometry.size, color: NSColor(colors.sidebarSelection).cgColor,
                                     reduceMotion: reduceMotion)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .padding(.top, 2)
        }
        .accessibilityLabel("侧栏导航")
        .focusEffectDisabled()
        .onChange(of: focused) { _, page in
            if page != keyboardFocus {
                keyboardFocus = NSApp.currentEvent?.type == .keyDown ? page : nil
            }
        }
    }

    private func group(_ title: String, _ destinations: [Page]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 15)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(destinations, id: \.self) { page in
                destination(page)
            }
        }
    }

    private func destination(_ page: Page) -> some View {
        let isCurrent = selected == page
        return Button {
            if NSApp.currentEvent?.type != .keyDown { keyboardFocus = nil }
            focused = page
            navigate(page)
        } label: {
            HStack(spacing: 11) {
                Image(systemName: page.symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isCurrent ? colors.onSidebarSelection : colors.primary)
                    .symbolVariant(isCurrent ? .fill : .none)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(page.rawValue)
            }
            .shelfType(.control, weight: isCurrent ? .bold : .medium)
            .foregroundStyle(isCurrent ? colors.onSidebarSelection : Color.primary)
            .padding(.horizontal, 15)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .overlay(alignment: .leading) {
                if focused == page && keyboardFocus == page {
                    Capsule().fill(isCurrent ? colors.onSidebarSelection : colors.primary)
                        .frame(width: 2, height: 13)
                        .padding(.leading, 4)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(DestinationStyle(selected: isCurrent))
        .anchorPreference(key: SidebarRowBounds.self, value: .bounds) { isCurrent ? $0 : nil }
        .focusable(interactions: .edit)
        .focused($focused, equals: page)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            let offset = press.key == .upArrow ? -1 : 1
            guard let index = Self.order.firstIndex(of: page), Self.order.indices.contains(index + offset) else {
                return .handled
            }
            let next = Self.order[index + offset]
            keyboardFocus = next
            focused = next
            navigate(next)
            return .handled
        }
    }
}

private struct DestinationStyle: ButtonStyle {
    @Environment(\.shelfColors) private var colors
    @Environment(\.shelfReduceMotion) private var reduceMotion
    @State private var hovered = false
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        let highlight = hovered && !selected
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .background {
                Capsule().fill(colors.ink.opacity(highlight ? 0.07 : 0))
                    .animation(reduceMotion ? nil : ShelfMotion.effects, value: highlight)
            }
            .onHover { hovered = $0 }
    }
}

private struct SidebarRowBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let next = nextValue() { value = next }
    }
}

private struct SidebarHighlight: NSViewRepresentable {
    let page: Page
    let bounds: CGRect?
    let canvasSize: CGSize
    let color: CGColor
    let reduceMotion: Bool

    func makeNSView(context: Context) -> SidebarHighlightView {
        SidebarHighlightView(frame: .zero)
    }

    func updateNSView(_ view: SidebarHighlightView, context: Context) {
        view.place(at: bounds, on: page, in: canvasSize, fill: color, reduceMotion: reduceMotion)
    }
}

final class SidebarHighlightView: NSView {
    static let animationKey = "sidebarSelectionPosition"
    let selectionLayer = CALayer()
    private var destination: Page?
    private var canvasSize = CGSize.zero
    private var destinationBounds: CGRect?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        selectionLayer.isHidden = true
        layer?.addSublayer(selectionLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { selectionLayer.removeAnimation(forKey: Self.animationKey) }
        else { alignToBackingPixels() }
    }

    override func viewDidHide() {
        super.viewDidHide()
        selectionLayer.removeAnimation(forKey: Self.animationKey)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        alignToBackingPixels()
    }

    private func alignToBackingPixels() {
        guard let destination, let fill = selectionLayer.backgroundColor else { return }
        place(at: destinationBounds, on: destination, in: canvasSize, fill: fill, reduceMotion: true)
    }

    func place(at bounds: CGRect?, on page: Page, in size: CGSize, fill: CGColor, reduceMotion: Bool) {
        let geometryChanged = canvasSize != size
        if reduceMotion || geometryChanged { selectionLayer.removeAnimation(forKey: Self.animationKey) }
        destinationBounds = bounds
        guard let bounds, !bounds.isEmpty, let layer else {
            selectionLayer.isHidden = true
            destination = nil
            selectionLayer.removeAnimation(forKey: Self.animationKey)
            return
        }
        // SwiftUI anchors use a top-left origin. The backing layer can use either orientation.
        let frame = layer.isGeometryFlipped ? bounds : CGRect(x: bounds.minX, y: size.height - bounds.maxY,
                                                               width: bounds.width, height: bounds.height)
        let aligned = window == nil ? frame : backingAlignedRect(frame, options: .alignAllEdgesNearest)
        let target = CGPoint(x: aligned.midX, y: aligned.midY)
        let move = selectionLayer.position != target
        let resize = selectionLayer.bounds.size != aligned.size
        let recolor = selectionLayer.backgroundColor != fill
        let animate = move && !resize && destination != nil && destination != page && !geometryChanged
            && window != nil && !isHiddenOrHasHiddenAncestor && !reduceMotion
        let start = animate ? displayedPosition : target
        destination = page
        canvasSize = size
        guard move || resize || recolor || selectionLayer.isHidden else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        selectionLayer.isHidden = false
        if resize {
            selectionLayer.bounds = CGRect(origin: .zero, size: aligned.size)
            selectionLayer.cornerRadius = aligned.height / 2
        }
        if recolor { selectionLayer.backgroundColor = fill }
        guard move else { return }
        selectionLayer.removeAnimation(forKey: Self.animationKey)
        selectionLayer.position = target
        if animate && start != target {
            let slide = CABasicAnimation(keyPath: #keyPath(CALayer.position))
            slide.fromValue = NSValue(point: start)
            slide.toValue = NSValue(point: target)
            slide.duration = min(0.18, 0.09 + Double(abs(target.y - start.y)) / 2_000)
            slide.timingFunction = ShelfMotion.standardTiming
            selectionLayer.add(slide, forKey: Self.animationKey)
        }
    }

    private var displayedPosition: CGPoint {
        if let position = selectionLayer.presentation()?.position { return position }
        // The model already holds the destination when selection changes before its first frame commits.
        let inFlight = selectionLayer.animation(forKey: Self.animationKey) as? CABasicAnimation
        return (inFlight?.fromValue as? NSValue)?.pointValue ?? selectionLayer.position
    }
}
