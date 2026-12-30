import AppKit
import SwiftUI

/// AppKit owns tracking, accessibility and the moving glass. Do not overlay a second gesture.
@available(macOS 27, *)
struct ShelfChoiceTabs<Value: Hashable>: NSViewRepresentable {
    @Binding var selection: Value
    let label: String
    let choices: [(String, Value)]

    @MainActor final class Coordinator: NSObject {
        var parent: ShelfChoiceTabs

        init(_ parent: ShelfChoiceTabs) { self.parent = parent }

        @objc func selectTab(_ control: NSSegmentedControl) {
            let index = control.selectedSegment
            guard control.isEnabled, parent.choices.indices.contains(index) else { return }
            let value = parent.choices[index].1
            if value != parent.selection { parent.selection = value }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: choices.map(\.0), trackingMode: .selectOne,
                                         target: context.coordinator, action: #selector(Coordinator.selectTab(_:)))
        control.setAccessibilityLabel(label)
        control.controlSize = .large
        control.segmentDistribution = .fillProportionally
        #if SHELF_MACOS27_SDK
        control.role = .tabs
        #else
        // SDK 26 lacks the declaration. On macOS 27 the public NSSegmentedControlRoleTabs raw value is 1.
        if control.responds(to: NSSelectorFromString("setRole:")) {
            control.setValue(NSNumber(value: 1), forKey: "role")
        }
        #endif
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        let previous = context.coordinator.parent
        context.coordinator.parent = self
        if previous.label != label { control.setAccessibilityLabel(label) }
        let enabled = context.environment.isEnabled
        if control.isEnabled != enabled { control.isEnabled = enabled }
        if !previous.choices.elementsEqual(choices, by: { $0.0 == $1.0 }) {
            if control.segmentCount != choices.count { control.segmentCount = choices.count }
            for (index, choice) in choices.enumerated() { control.setLabel(choice.0, forSegment: index) }
        }
        let index = choices.firstIndex { $0.1 == selection } ?? -1
        if control.selectedSegment != index { control.selectedSegment = index }
    }
}

/// The preview never writes to the filter binding. A single release commits the target.
struct ShelfChoiceSlider: View {
    typealias Slot = ShelfChoiceTrack.Slot
    @Environment(\.isEnabled) private var enabled
    @Environment(\.shelfReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState
    @GestureState private var dragging = false
    @State private var lens = ShelfChoiceTrack.Lens()
    @State private var hover: Int?
    @State private var cancelled = false
    let slots: [Slot]
    let choose: (Int) -> Void

    var body: some View {
        let rail = ShelfChoiceRail(slots: slots)
        let active = enabled && !cancelled && dragging
        ShelfChoiceTrack(slots: restingSlots, lens: active ? lens : nil)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                let next: Int?
                if enabled, case .active(let location) = phase { next = rail.index(at: location) }
                else { next = nil }
                if next != hover { hover = next }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { value, state, _ in
                    let sample = enabled && !cancelled
                        ? rail.preview(from: value.startLocation, to: value.location, reduceMotion: reduceMotion) : nil
                    // Preview directly on the track. SwiftUI observes only the gesture lifetime.
                    let crossed = lens.preview?.target != sample?.target
                    lens.preview = sample
                    if !state {
                        lens.track = nil
                        state = true
                    } else if crossed {
                        lens.track?.retarget(lens.highlight(slots), frame: sample?.frame)
                    } else if let frame = sample?.frame {
                        lens.track?.moveLens(to: frame)
                    }
                }
                .onEnded { value in
                    guard enabled, !cancelled, let target = rail.index(at: value.location) else { return }
                    choose(target)
                })
            .allowsWindowActivationEvents(true)
            .onChange(of: dragging) { if !dragging { cancelled = false } }
            .onChange(of: activeState) { if activeState == .inactive && dragging { cancelled = true } }
            .onChange(of: enabled) { if !enabled && dragging { cancelled = true } }
    }

    private var restingSlots: [Slot] {
        guard enabled, let hover, slots.indices.contains(hover) else { return slots }
        var result = slots
        result[hover].highlight = max(slots[hover].highlight, 0.08)
        return result
    }
}

struct ShelfChoiceRail {
    typealias Preview = (target: Int, frame: CGRect?)
    let slots: [ShelfChoiceTrack.Slot]

    func index(at point: CGPoint) -> Int? {
        guard let first = slots.first, let last = slots.last,
              first.rect.union(last.rect).insetBy(dx: -2, dy: -2).contains(point) else { return nil }
        var nearest: Int?
        var distance = CGFloat.infinity
        for index in slots.indices {
            let rect = slots[index].rect
            let gap = max(rect.minX - point.x, point.x - rect.maxX)
            if gap <= 0 { return index }
            if gap < distance { nearest = index; distance = gap }
        }
        return nearest
    }

    func preview(from start: CGPoint, to location: CGPoint, reduceMotion: Bool) -> Preview? {
        guard let target = index(at: location) else { return nil }
        guard !reduceMotion else { return (target, nil) }
        let origin = slots[index(at: start) ?? target].rect
        // Preserve the grab point initially and center the lens as it enters a new slot.
        let dx = location.x - start.x
        let weight = max(0, 1 - abs(dx) / max(origin.width, 1))
        let x = location.x + (origin.midX - start.x) * weight
        var rect = slots[target].rect
        for i in slots.indices.dropFirst() {
            let a = slots[i - 1].rect, b = slots[i].rect
            guard x >= min(a.midX, b.midX), x <= max(a.midX, b.midX), a.midX != b.midX else { continue }
            let t = (x - a.midX) / (b.midX - a.midX)
            let width = a.width + (b.width - a.width) * t + 24 * t * (1 - t)
            rect = CGRect(x: x - width / 2, y: a.minY, width: width, height: a.height)
            break
        }
        return (target, rect.insetBy(dx: 0, dy: -1))
    }
}

/// SwiftUI owns layout, input and accessibility. Core Animation interpolates the visible strip.
struct ShelfChoiceTrack: NSViewRepresentable {
    struct Slot: Equatable {
        let title: String
        let rect: CGRect
        let selected: Bool
        let pressed: Bool
        var highlight: Double
        var surfaceHighlight: Double { selected ? 0 : highlight }
    }

    final class Lens {
        weak var track: Track?
        var preview: ShelfChoiceRail.Preview?

        func highlight(_ slots: [Slot]) -> [Slot] {
            guard let target = preview?.target, slots.indices.contains(target) else { return slots }
            return slots.enumerated().map { index, slot in
                Slot(title: slot.title, rect: slot.rect, selected: index == target,
                     pressed: false, highlight: index == target ? 0.16 : 0)
            }
        }
    }

    @Environment(\.shelfColors) private var colors
    @Environment(\.shelfReduceMotion) private var reduceMotion
    let slots: [Slot]
    let lens: Lens?

    func makeNSView(context: Context) -> Track { Track(frame: .zero) }
    func updateNSView(_ view: Track, context: Context) {
        lens?.track = view
        view.update(lens?.highlight(slots) ?? slots, colors: colors, reduceMotion: reduceMotion,
                    lens: reduceMotion ? nil : lens?.preview?.frame)
    }

    final class Track: NSView {
        static let animationKey = "choicePath"
        let selection = CAShapeLayer()
        private var previous: [Slot] = []
        private var glassLens: NSView?
        private var previousLens: CGRect?
        private var palette: ShelfColors?
        private var reduced = false
        private var primary: CGColor?
        private var muted: CGColor?
        private var segments: [Segment] = []

        private final class Segment {
            let surface = CAShapeLayer()
            let text = CATextLayer()

            init(parent: CALayer, below selection: CALayer, scale: CGFloat) {
                surface.contentsScale = scale
                parent.insertSublayer(surface, below: selection)
                let font = ShelfTableCellStyle.label.font
                text.font = font
                text.fontSize = font.pointSize
                text.alignmentMode = .center
                text.contentsScale = scale
                text.zPosition = 1
                parent.addSublayer(text)
            }

            func settle() {
                surface.removeAllAnimations()
                text.removeAllAnimations()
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

        func update(_ slots: [Slot], colors: ShelfColors, reduceMotion: Bool, lens: CGRect? = nil) {
            if reduceMotion && !reduced { settle() }
            reduced = reduceMotion
            guard slots != previous || palette != colors || previousLens != lens else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let border = colors.showBorders ? colors.controlBorderWidth : 0
            let paletteChanged = palette != colors
            if paletteChanged {
                primary = NSColor(colors.primary).cgColor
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
            let lensChanged = previousLens != lens || paletteChanged
            for (i, slot) in slots.enumerated() where !sameLayout || previous[i] != slot {
                let label = segments[i]
                let surface = label.surface
                if !sameLayout {
                    surface.strokeColor = selection.strokeColor
                    surface.lineWidth = border
                    label.text.bounds = CGRect(x: 0, y: 0, width: slot.rect.width, height: 16)
                    label.text.position = CGPoint(x: slot.rect.midX, y: slot.rect.midY)
                }
                if !sameLayout || previous[i].pressed != slot.pressed {
                    let inset = border / 2 + (slot.pressed ? 1 : 0)
                    let rect = slot.rect.insetBy(dx: inset, dy: inset)
                    let radius = rect.height / 2
                    let shape = rect.isEmpty ? nil : CGPath(roundedRect: rect, cornerWidth: radius,
                                                           cornerHeight: radius, transform: nil)
                    set(shape, on: surface, duration: duration)
                }
                if !sameLayout || previous[i].surfaceHighlight != slot.surfaceHighlight {
                    tint(surface, base: colors.containerHigh, ink: colors.muted,
                         highlight: slot.surfaceHighlight, animated: continuous)
                }
                if !previous.indices.contains(i) || previous[i].title != slot.title {
                    label.text.string = slot.title
                }
                guard !sameLayout || previous[i].selected != slot.selected else { continue }
                let ink = slot.selected ? primary : muted
                if continuous {
                    animate(label.text, key: "foregroundColor", to: ink, duration: lens == nil ? ShelfMotion.selectionDuration : 0.06)
                }
                label.text.foregroundColor = ink
            }
            if let current, let lens {
                if lensChanged { positionLens(lens, border: border, duration: previousLens == nil ? duration : 0) }
                if previousLens == nil || paletteChanged {
                    tint(selection, base: colors.panel, ink: colors.primary,
                         highlight: slots[current].highlight, animated: continuous)
                }
            } else if let current {
                if previousLens != nil || !sameLayout || old != current || previous[current].pressed != slots[current].pressed {
                    set(segments[current].surface.path, on: selection, duration: duration)
                }
                if previousLens != nil || paletteChanged || old.map({ previous[$0].highlight }) != slots[current].highlight {
                    tint(selection, base: colors.panel, ink: colors.primary,
                         highlight: slots[current].highlight, animated: continuous && old != nil)
                }
            } else {
                set(nil, on: selection, duration: 0)
            }
            if lensChanged { updateGlassLens(colors.usesControlGlass ? lens : nil) }
            previousLens = lens
            previous = slots
            palette = colors
        }

        fileprivate func retarget(_ slots: [Slot], frame: CGRect?) {
            guard let palette else { return }
            update(slots, colors: palette, reduceMotion: reduced, lens: reduced ? nil : frame)
        }

        fileprivate func moveLens(to frame: CGRect) {
            guard let previousLens, previousLens != frame, let palette, !reduced else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            positionLens(frame, border: selection.lineWidth, duration: 0)
            if palette.usesControlGlass { updateGlassLens(frame) }
            self.previousLens = frame
            CATransaction.commit()
        }

        private func positionLens(_ frame: CGRect, border: CGFloat, duration: TimeInterval) {
            let rect = frame.insetBy(dx: border / 2, dy: border / 2)
            let radius = rect.height / 2
            let shape = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            set(shape, on: selection, duration: duration)
        }

        private func updateGlassLens(_ rect: CGRect?) {
            #if canImport(SwiftUI, _version: 7.0)
            if #available(macOS 26, *), let rect {
                let glass = (glassLens as? NSGlassEffectView) ?? NSGlassEffectView(frame: rect)
                if glassLens == nil {
                    glass.wantsLayer = true
                    addSubview(glass)
                    glassLens = glass
                }
                if glass.cornerRadius != rect.height / 2 { glass.cornerRadius = rect.height / 2 }
                // AppKit solves the enclosing layout on a frame resize. Composite small changes
                // until stretching the capsule radius would move its edge by one backing pixel.
                let base = glass.frame
                let stretch = rect.width / (glass.layer?.bounds.width ?? base.width)
                if let layer = glass.layer, base.height == rect.height, stretch.isFinite,
                   abs(stretch - 1) * glass.cornerRadius * selection.contentsScale <= 1 {
                    let delta = rect.minX + rect.width * layer.anchorPoint.x - layer.position.x
                    let move = CGAffineTransform(translationX: delta, y: rect.midY - base.midY)
                    layer.setAffineTransform(move.scaledBy(x: stretch, y: 1))
                } else {
                    glass.layer?.setAffineTransform(.identity)
                    glass.frame = rect
                }
                if glass.isHidden { glass.isHidden = false }
                if !selection.isHidden { selection.isHidden = true }
                return
            }
            #endif
            guard selection.isHidden else { return }
            glassLens?.layer?.setAffineTransform(.identity)
            glassLens?.isHidden = true
            selection.isHidden = false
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
    }
}
