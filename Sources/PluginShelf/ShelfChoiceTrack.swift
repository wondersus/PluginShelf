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
        context.coordinator.parent = self
        control.setAccessibilityLabel(label)
        control.isEnabled = context.environment.isEnabled
        if control.segmentCount != choices.count { control.segmentCount = choices.count }
        for index in choices.indices where control.label(forSegment: index) != choices[index].0 {
            control.setLabel(choices[index].0, forSegment: index)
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
    @GestureState private var drag: DragGesture.Value?
    @State private var hover: Int?
    @State private var cancelled = false
    let slots: [Slot]
    let choose: (Int) -> Void

    var body: some View {
        let target = drag.flatMap { cancelled ? nil : index(at: $0.location) }
        let preview = target.map { index in
            slots.indices.map { i in
                Slot(title: slots[i].title, rect: slots[i].rect, selected: i == index,
                     pressed: false, highlight: i == index ? 0.16 : 0)
            }
        }
        ShelfChoiceTrack(slots: preview ?? restingSlots, lens: lens(for: target))
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                let next: Int?
                if case .active(let location) = phase { next = index(at: location) }
                else { next = nil }
                if next != hover { hover = next }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .updating($drag) { value, state, _ in state = value }
                .onEnded { value in
                    guard !cancelled, let target = index(at: value.location) else { return }
                    choose(target)
                })
            .allowsWindowActivationEvents(true)
            .onChange(of: drag == nil) { if drag == nil { cancelled = false } }
            .onChange(of: activeState) { if activeState == .inactive && drag != nil { cancelled = true } }
            .onChange(of: enabled) { if !enabled && drag != nil { cancelled = true } }
    }

    private var restingSlots: [Slot] {
        guard enabled, let hover, slots.indices.contains(hover) else { return slots }
        var result = slots
        result[hover].highlight = max(slots[hover].highlight, 0.08)
        return result
    }

    private func index(at point: CGPoint) -> Int? {
        guard enabled, let first = slots.first, let last = slots.last,
              first.rect.union(last.rect).insetBy(dx: -2, dy: -2).contains(point) else { return nil }
        return slots.indices.first { slots[$0].rect.insetBy(dx: -1, dy: -2).contains(point) }
            ?? (abs(first.rect.midX - point.x) < abs(last.rect.midX - point.x) ? 0 : slots.count - 1)
    }

    private func lens(for target: Int?) -> CGRect? {
        guard let target, let drag, !reduceMotion else { return nil }
        let start = index(at: drag.startLocation) ?? target
        let origin = slots[start].rect
        // Preserve the grab point initially and center the lens as it enters a new slot.
        let dx = drag.translation.width
        let weight = max(0, 1 - abs(dx) / max(origin.width, 1))
        let x = drag.location.x + (origin.midX - drag.startLocation.x) * weight
        var rect = slots[target].rect
        for i in slots.indices.dropFirst() {
            let a = slots[i - 1].rect, b = slots[i].rect
            guard x >= min(a.midX, b.midX), x <= max(a.midX, b.midX), a.midX != b.midX else { continue }
            let t = (x - a.midX) / (b.midX - a.midX)
            let width = a.width + (b.width - a.width) * t + 24 * t * (1 - t)
            rect = CGRect(x: x - width / 2, y: a.minY, width: width, height: a.height)
            break
        }
        return rect.insetBy(dx: 0, dy: -1)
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
    }

    @Environment(\.shelfColors) private var colors
    @Environment(\.shelfReduceMotion) private var reduceMotion
    let slots: [Slot]
    var lens: CGRect? = nil

    func makeNSView(context: Context) -> Track { Track(frame: .zero) }
    func updateNSView(_ view: Track, context: Context) {
        view.update(slots, colors: colors, reduceMotion: reduceMotion, lens: lens)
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
            let trackingChanged = (lens == nil) != (previousLens == nil)
            for (i, slot) in slots.enumerated() where !sameLayout || previous[i] != slot {
                let label = segments[i]
                let surface = label.surface
                if !sameLayout {
                    surface.strokeColor = selection.strokeColor
                    surface.lineWidth = border
                    label.text.bounds = CGRect(x: 0, y: 0, width: slot.rect.width, height: 16)
                    label.text.position = CGPoint(x: slot.rect.midX, y: slot.rect.midY)
                }
                if !sameLayout || previous[i].pressed != slot.pressed || previous[i].selected != slot.selected {
                    let inset = border / 2 + (slot.pressed ? 1 : 0)
                    let rect = slot.rect.insetBy(dx: inset, dy: inset)
                    let radius = rect.height / 2
                    let shape = rect.isEmpty ? nil : CGPath(roundedRect: rect, cornerWidth: radius,
                                                           cornerHeight: radius, transform: nil)
                    set(shape, on: surface, duration: duration)
                }
                if !sameLayout || previous[i].highlight != slot.highlight || previous[i].selected != slot.selected {
                    tint(surface, base: colors.containerHigh, ink: colors.muted,
                         highlight: slot.selected ? 0 : slot.highlight, animated: continuous)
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
                let rect = lens.insetBy(dx: border / 2, dy: border / 2)
                let shape = CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil)
                set(shape, on: selection, duration: previousLens == nil ? duration : 0)
                if trackingChanged || paletteChanged {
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
            updateGlassLens(colors.usesControlGlass ? lens : nil)
            previousLens = lens
            previous = slots
            palette = colors
        }

        private func updateGlassLens(_ rect: CGRect?) {
            #if canImport(SwiftUI, _version: 7.0)
            if #available(macOS 26, *), let rect {
                let glass = (glassLens as? NSGlassEffectView) ?? NSGlassEffectView(frame: rect)
                if glassLens == nil {
                    addSubview(glass)
                    glassLens = glass
                }
                glass.cornerRadius = rect.height / 2
                glass.frame = rect
                glass.isHidden = false
                selection.isHidden = true
                return
            }
            #endif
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
