import AppKit
import SwiftUI

/// SwiftUI owns layout, input and accessibility. Core Animation interpolates the visible strip.
struct ShelfChoiceTrack: NSViewRepresentable {
    struct Slot: Equatable {
        let title: String
        let rect: CGRect
        let selected: Bool
        let pressed: Bool
        let highlight: Double
    }

    @Environment(\.shelfColors) private var colors
    @Environment(\.shelfReduceMotion) private var reduceMotion
    let slots: [Slot]

    func makeNSView(context: Context) -> Track { Track(frame: .zero) }
    func updateNSView(_ view: Track, context: Context) {
        view.update(slots, colors: colors, reduceMotion: reduceMotion)
    }

    final class Track: NSView {
        static let animationKey = "choicePath"
        let selection = CAShapeLayer()
        private var previous: [Slot] = []
        private var palette: ShelfColors?
        private var reduced = false
        private var primary: CGColor?
        private var muted: CGColor?
        private var segments: [Segment] = []

        private final class Segment {
            let surface = CAShapeLayer()
            let text = CATextLayer()
            let check = CAShapeLayer()

            init(parent: CALayer, below selection: CALayer, scale: CGFloat) {
                surface.contentsScale = scale
                parent.insertSublayer(surface, below: selection)
                let font = ShelfTableCellStyle.label.font
                text.font = font
                text.fontSize = font.pointSize
                text.alignmentMode = .center
                text.contentsScale = scale
                let tick = CGMutablePath()
                tick.move(to: CGPoint(x: 1.5, y: 5.5))
                tick.addLine(to: CGPoint(x: 4.5, y: 8.5))
                tick.addLine(to: CGPoint(x: 10.5, y: 1.5))
                check.path = tick
                check.bounds = CGRect(x: 0, y: 0, width: 12, height: 10)
                check.lineCap = .round
                check.lineJoin = .round
                check.lineWidth = 1.7
                check.fillColor = nil
                check.contentsScale = scale
                parent.addSublayer(text)
                parent.addSublayer(check)
            }

            func settle() {
                surface.removeAllAnimations()
                text.removeAllAnimations()
                check.removeAllAnimations()
            }
        }

        override var isFlipped: Bool { true }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.addSublayer(selection)
        }

        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { settle() }
            else { updateScale() }
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            updateScale()
        }

        private func updateScale() {
            let scale = window?.backingScaleFactor ?? 1
            selection.contentsScale = scale
            for label in segments {
                label.surface.contentsScale = scale
                label.text.contentsScale = scale
                label.check.contentsScale = scale
            }
        }

        override func viewDidHide() {
            super.viewDidHide()
            settle()
        }

        override func viewWillStartLiveResize() {
            super.viewWillStartLiveResize()
            settle()
        }

        private func settle() {
            selection.removeAllAnimations()
            for segment in segments { segment.settle() }
        }

        func update(_ slots: [Slot], colors: ShelfColors, reduceMotion: Bool) {
            if reduceMotion && !reduced { settle() }
            reduced = reduceMotion
            guard slots != previous || palette != colors else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let border = colors.showBorders ? colors.controlBorderWidth : 0
            let paletteChanged = palette != colors
            if paletteChanged {
                primary = NSColor(colors.onPrimaryContainer).cgColor
                muted = NSColor(colors.muted).cgColor
                selection.strokeColor = colors.showBorders ? NSColor(colors.outline).cgColor : nil
                selection.lineWidth = border
            }
            let old = previous.firstIndex(where: \.selected)
            let current = slots.firstIndex(where: \.selected)
            let sameLayout = !paletteChanged && previous.elementsEqual(slots, by: { $0.rect == $1.rect })
            let continuous = sameLayout && !reduceMotion && window?.inLiveResize == false && !isHiddenOrHasHiddenAncestor
            if !continuous && !reduceMotion { settle() }
            guard let layer, let primary, let muted else { return }
            while segments.count > slots.count {
                let oldLabel = segments.removeLast()
                oldLabel.surface.removeFromSuperlayer()
                oldLabel.text.removeFromSuperlayer()
                oldLabel.check.removeFromSuperlayer()
            }
            while segments.count < slots.count {
                segments.append(Segment(parent: layer, below: selection, scale: window?.backingScaleFactor ?? 1))
            }
            let duration: TimeInterval
            if continuous, let old, let current {
                let distance = abs(slots[current].rect.midX - slots[old].rect.midX)
                duration = old == current ? 0.09 : min(0.22, 0.14 + distance / 4_000)
            } else {
                duration = 0
            }
            let minX = min(slots.first?.rect.minX ?? 0, slots.last?.rect.minX ?? 0)
            let maxX = max(slots.first?.rect.maxX ?? 0, slots.last?.rect.maxX ?? 0)
            for (i, slot) in slots.enumerated() where !sameLayout || previous[i] != slot {
                let label = segments[i]
                let surface = label.surface
                if !sameLayout {
                    surface.strokeColor = selection.strokeColor
                    surface.lineWidth = border
                    label.text.bounds = CGRect(x: 0, y: 0, width: slot.rect.width, height: 16)
                    label.check.position = CGPoint(x: slot.rect.minX + 13, y: slot.rect.midY)
                    label.check.strokeColor = primary
                }
                if !sameLayout || previous[i].pressed != slot.pressed || previous[i].selected != slot.selected {
                    let rect = slot.rect.insetBy(dx: border / 2, dy: border / 2)
                    let radius = rect.height / 2
                    let inner = slot.pressed ? 8 : slot.selected ? radius : 5
                    let left = slot.rect.minX == minX ? radius : inner
                    let right = slot.rect.maxX == maxX ? radius : inner
                    let shape = rect.isEmpty ? nil : Self.outline(rect, left: left, right: right)
                    set(shape, on: surface, duration: duration)
                    if slot.selected { set(shape, on: selection, duration: duration) }
                }
                if !sameLayout || previous[i].highlight != slot.highlight {
                    tint(surface, base: colors.containerHigh, ink: colors.muted,
                         highlight: slot.highlight, animated: continuous)
                }
                if !previous.indices.contains(i) || previous[i].title != slot.title {
                    label.text.string = slot.title
                }
                guard !sameLayout || previous[i].selected != slot.selected else { continue }
                let position = CGPoint(x: slot.rect.midX + (slot.selected ? 7 : 0), y: slot.rect.midY)
                let ink = slot.selected ? primary : muted
                let scale: CGFloat = slot.selected ? 1 : 0.55
                let opacity: Float = slot.selected ? 1 : 0
                if continuous {
                    animate(label.text, key: "position", to: NSValue(point: position))
                    animate(label.text, key: "foregroundColor", to: ink)
                    animate(label.check, key: "opacity", to: opacity)
                    animate(label.check, key: "transform.scale", to: scale)
                }
                label.text.position = position
                label.text.foregroundColor = ink
                label.check.opacity = opacity
                label.check.transform = CATransform3DMakeScale(scale, scale, 1)
            }
            if current == nil {
                set(nil, on: selection, duration: 0)
            } else if let current, paletteChanged || old.map({ previous[$0].highlight }) != slots[current].highlight {
                tint(selection, base: colors.primaryContainer, ink: colors.onPrimaryContainer,
                     highlight: slots[current].highlight, animated: continuous && old != nil)
            }
            previous = slots
            palette = colors
        }

        private func tint(_ surface: CAShapeLayer, base: Color, ink: Color, highlight: Double, animated: Bool) {
            let fill = NSColor(highlight > 0 ? base.mix(with: ink, by: highlight) : base).cgColor
            guard surface.fillColor != fill else { return }
            if animated {
                animate(surface, key: "fillColor", to: fill, duration: 0.12)
            }
            surface.fillColor = fill
        }

        private func animate(_ layer: CALayer, key: String, to target: Any,
                             duration: TimeInterval = ShelfMotion.selectionDuration) {
            let animation = CABasicAnimation(keyPath: key)
            let active = layer.animation(forKey: key) as? CABasicAnimation
            animation.fromValue = active == nil ? layer.value(forKeyPath: key)
                : layer.presentation()?.value(forKeyPath: key) ?? active?.fromValue
            animation.toValue = target
            animation.duration = duration
            animation.timingFunction = ShelfMotion.standardTiming
            layer.add(animation, forKey: key)
        }

        private func set(_ path: CGPath?, on shape: CAShapeLayer, duration: TimeInterval) {
            guard duration > 0, let path else {
                shape.removeAnimation(forKey: Self.animationKey)
                shape.path = path
                return
            }
            guard shape.path != path else { return }
            let active = shape.animation(forKey: Self.animationKey) as? CABasicAnimation
            let start: Any? = active == nil ? shape.path : (shape.presentation()?.path as Any? ?? active?.fromValue)
            shape.removeAnimation(forKey: Self.animationKey)
            shape.path = path
            guard let start else { return }
            let animation = CABasicAnimation(keyPath: #keyPath(CAShapeLayer.path))
            animation.fromValue = start
            animation.toValue = path
            animation.duration = duration
            animation.timingFunction = ShelfMotion.standardTiming
            shape.add(animation, forKey: Self.animationKey)
        }

        // Keep the same commands even when two corners meet, so a narrow AU pill
        // can interpolate directly into a wide format or a pressed segment.
        private static func outline(_ rect: CGRect, left l: CGFloat, right r: CGFloat) -> CGPath {
            let x = rect.minX, y = rect.minY, w = rect.maxX, h = rect.maxY
            let p = CGMutablePath()
            let k: CGFloat = 0.44771525
            p.move(to: CGPoint(x: x + l, y: y))
            p.addLine(to: CGPoint(x: w - r, y: y))
            p.addCurve(to: CGPoint(x: w, y: y + r), control1: CGPoint(x: w - r*k, y: y), control2: CGPoint(x: w, y: y + r*k))
            p.addLine(to: CGPoint(x: w, y: h - r))
            p.addCurve(to: CGPoint(x: w - r, y: h), control1: CGPoint(x: w, y: h - r*k), control2: CGPoint(x: w - r*k, y: h))
            p.addLine(to: CGPoint(x: x + l, y: h))
            p.addCurve(to: CGPoint(x: x, y: h - l), control1: CGPoint(x: x + l*k, y: h), control2: CGPoint(x: x, y: h - l*k))
            p.addLine(to: CGPoint(x: x, y: y + l))
            p.addCurve(to: CGPoint(x: x + l, y: y), control1: CGPoint(x: x, y: y + l*k), control2: CGPoint(x: x + l*k, y: y))
            p.closeSubpath()
            return p
        }
    }
}
