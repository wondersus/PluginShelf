import AppKit
import SwiftUI

@MainActor
enum ShelfTableHeader {
    private static let background = NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return NSColor(ShelfColors(dark: dark, contrast: false, showBorders: false).panel)
    }

    static func apply(to table: NSTableView) {
        guard let clip = table.headerView?.superview as? NSClipView else { return }
        clip.backgroundColor = background
        clip.drawsBackground = true
    }
}

struct ShelfRowSelection: ViewModifier {
    @Environment(\.shelfColors) private var colors
    let selected: Bool
    var uniformRowHeight: CGFloat?

    func body(content: Content) -> some View {
        content
            .foregroundStyle(colors.rowInk(selected: selected))
            .modifier(ShelfSelectionBackground(fill: selected ? colors.rowSelection : nil, uniformRowHeight: uniformRowHeight))
    }
}

private struct RowSelectionAnchor: NSViewRepresentable {
    let fill: CGColor?
    let reduceMotion: Bool
    let uniformRowHeight: CGFloat?

    func makeNSView(context: Context) -> Anchor {
        let view = Anchor()
        view.uniformRowHeight = uniformRowHeight
        return view
    }

    func updateNSView(_ view: Anchor, context: Context) {
        view.apply(fill, reduceMotion: reduceMotion)
    }

    static func dismantleNSView(_ view: Anchor, coordinator: ()) {
        view.detach()
    }

    final class Anchor: NSView {
        private static let pendingStyleUpdates = NSHashTable<NSTableView>(options: [.weakMemory, .objectPointerPersonality])

        private var fill: CGColor?
        var uniformRowHeight: CGFloat?
        private weak var row: NSTableRowView?
        private var highlight = ShelfRowHighlight()

        func apply(_ fill: CGColor?, reduceMotion: Bool) {
            let changed = self.fill != fill
            let toggled = (self.fill == nil) != (fill == nil)
            self.fill = fill
            if reduceMotion { highlight.settle() }
            if changed || row == nil { attach(animate: toggled && !reduceMotion) }
        }

        override func viewWillMove(toSuperview newSuperview: NSView?) {
            detach()
            super.viewWillMove(toSuperview: newSuperview)
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            attach()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { detach() }
            else { attach() }
        }

        override func viewDidHide() {
            super.viewDidHide()
            highlight.settle()
        }

        override func layout() {
            super.layout()
            if row == nil || fill != nil { attach() }
        }

        func detach() {
            highlight.remove()
            row = nil
        }

        private func attach(animate: Bool = false) {
            var ancestor = superview
            while let view = ancestor, !(view is NSTableRowView) { ancestor = view.superview }
            guard window != nil, let containingRow = ancestor as? NSTableRowView else {
                detach()
                return
            }
            let sameRow = row === containingRow
            if !sameRow {
                detach()
                guard let table = containingRow.enclosingScrollView?.documentView as? NSTableView else { return }
                Self.scheduleTableStyle(for: table, uniformRowHeight: uniformRowHeight)
                row = containingRow
            }
            let continuesOnScreen = animate && sameRow && !containingRow.isHiddenOrHasHiddenAncestor
            if let fill {
                highlight.show(in: containingRow, fill: fill, inset: 8, animate: continuesOnScreen)
            } else {
                highlight.hide(animate: continuesOnScreen)
            }
        }

        private static func scheduleTableStyle(for table: NSTableView, uniformRowHeight: CGFloat?) {
            guard table.selectionHighlightStyle != .none, !pendingStyleUpdates.contains(table) else { return }
            pendingStyleUpdates.add(table)
            // AppKit can attach a row while its table delegate is still creating cells.
            DispatchQueue.main.async { [weak table] in
                guard let table else { return }
                pendingStyleUpdates.remove(table)
                // Let SwiftUI set the scaled two-line height before turning off reentrant row measurement.
                if let uniformRowHeight, table.rowHeight >= uniformRowHeight { table.usesAutomaticRowHeights = false }
                if table.selectionHighlightStyle != .none { table.selectionHighlightStyle = .none }
                ShelfTableHeader.apply(to: table)
            }
        }
    }
}

/// A row owns its own background layer, so the compositor can fade selection
/// independently of row layout and the table can reuse rows immediately.
@MainActor
struct ShelfRowHighlight {
    static let animationKey = "selectionOpacity"
    static let verticalInset: CGFloat = 1
    private weak var layer: CALayer?

    mutating func show(in row: NSTableRowView, fill: CGColor, inset: CGFloat, cornerRadius: CGFloat = 7, animate: Bool) {
        let frame = row.bounds.insetBy(dx: inset, dy: Self.verticalInset)
        guard !frame.isEmpty else { remove(); return }
        if let layer, layer.superlayer === row.layer, layer.opacity == 1,
           layer.frame == frame, layer.cornerRadius == cornerRadius, layer.backgroundColor == fill { return }

        let needsAttachment = layer == nil || row.layer == nil || layer?.superlayer !== row.layer
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let backdrop = layer ?? CALayer()
        if needsAttachment {
            if row.layer == nil { row.wantsLayer = true }
            row.layer?.insertSublayer(backdrop, at: 0)
            backdrop.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            layer = backdrop
        }
        if backdrop.cornerRadius != cornerRadius { backdrop.cornerRadius = cornerRadius }
        if backdrop.frame != frame { backdrop.frame = frame }
        if backdrop.backgroundColor != fill { backdrop.backgroundColor = fill }
        if needsAttachment || backdrop.opacity != 1 {
            let start = animate ? displayedOpacity(of: backdrop, fallback: 0.58) : 1
            setOpacity(1, from: start, on: backdrop, duration: ShelfMotion.rowDuration)
        }
    }

    mutating func hide(animate: Bool) {
        guard animate else { remove(); return }
        guard let layer, layer.opacity > 0 else { return }
        let start = displayedOpacity(of: layer, fallback: Double(layer.opacity))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        setOpacity(0, from: start, on: layer, duration: 0.09)
        CATransaction.commit()
    }

    private func displayedOpacity(of layer: CALayer, fallback: Double) -> Double {
        guard let active = layer.animation(forKey: Self.animationKey) as? CABasicAnimation else { return fallback }
        if let opacity = layer.presentation()?.opacity { return Double(opacity) }
        return (active.fromValue as? NSNumber)?.doubleValue ?? fallback
    }

    private func setOpacity(_ opacity: Float, from start: Double, on layer: CALayer, duration: TimeInterval) {
        layer.opacity = opacity
        layer.removeAnimation(forKey: Self.animationKey)
        if opacity == 0 {
            CATransaction.setCompletionBlock { [weak layer] in
                // A new selection can reverse this fade before the completion runs.
                guard let layer, layer.opacity == 0, layer.animation(forKey: Self.animationKey) == nil else { return }
                layer.removeFromSuperlayer()
            }
        }
        guard start != Double(opacity) else { return }
        let fade = CABasicAnimation(keyPath: #keyPath(CALayer.opacity))
        fade.fromValue = start
        fade.toValue = Double(opacity)
        fade.duration = duration
        fade.timingFunction = ShelfMotion.standardTiming
        layer.add(fade, forKey: Self.animationKey)
    }

    mutating func settle() {
        if layer?.opacity == 0 { remove() }
        else { layer?.removeAnimation(forKey: Self.animationKey) }
    }

    mutating func remove() {
        layer?.removeAnimation(forKey: Self.animationKey)
        layer?.removeFromSuperlayer()
        layer = nil
    }
}

extension View {
    func shelfCheckBackground(_ checked: Bool, colors: ShelfColors) -> some View {
        modifier(ShelfSelectionBackground(fill: checked ? colors.rowSelection : nil))
    }
}

private struct ShelfSelectionBackground: ViewModifier {
    @Environment(\.shelfReduceMotion) private var reduceMotion
    let fill: Color?
    var uniformRowHeight: CGFloat?

    func body(content: Content) -> some View {
        content.background {
            RowSelectionAnchor(fill: fill.map { NSColor($0).cgColor }, reduceMotion: reduceMotion, uniformRowHeight: uniformRowHeight)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
