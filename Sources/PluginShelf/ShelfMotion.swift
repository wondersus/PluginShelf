import AppKit
import SwiftUI

enum ShelfMotion {
    static let spatial = Animation.smooth(duration: 0.18, extraBounce: 0)
    static let effects = Animation.easeOut(duration: 0.12)
    static let selection = Animation.easeOut(duration: 0.16)
    static let inspector = Animation.easeOut(duration: 0.16)
    static let inspectorTransition: AnyTransition = .offset(x: 6, y: 0).combined(with: .opacity)
    static let rowDuration: TimeInterval = 0.14
    static let pageArrivalKey = "pageArrival"

    @MainActor
    static func fadePageArrival(on layer: CALayer) {
        guard layer.animation(forKey: pageArrivalKey) == nil else { return }
        let fade = CABasicAnimation(keyPath: #keyPath(CALayer.opacity))
        fade.fromValue = 0.11
        fade.toValue = 0
        fade.duration = 0.12
        fade.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: pageArrivalKey)
    }
}

private enum ShelfMotionOverride: EnvironmentKey {
    static let defaultValue: Bool? = nil
}

extension EnvironmentValues {
    var shelfMotionOverride: Bool? {
        get { self[ShelfMotionOverride.self] }
        set { self[ShelfMotionOverride.self] = newValue }
    }

    var shelfReduceMotion: Bool { shelfMotionOverride ?? accessibilityReduceMotion }
}

struct ShelfSelectionBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let next = nextValue() { value = next }
    }
}

/// Animate the inspector independently of the adjacent native table's layout.
struct ShelfInspectorPresentation<Content: View>: View {
    @Environment(\.shelfReduceMotion) private var reduceMotion
    let isVisible: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack(alignment: .trailing) {
            if isVisible {
                content().transition(reduceMotion ? .identity : ShelfMotion.inspectorTransition)
            }
        }
        .animation(reduceMotion ? nil : ShelfMotion.inspector, value: isVisible)
        .transaction { transaction in
            if reduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
        .allowsHitTesting(isVisible)
        .accessibilityHidden(!isVisible)
    }
}

struct ShelfArrival<Trigger: Equatable>: NSViewRepresentable {
    @Environment(\.shelfColors) private var colors
    @Environment(\.shelfReduceMotion) private var reduceMotion
    let trigger: Trigger

    func makeNSView(context: Context) -> Surface { Surface(trigger: trigger) }

    func updateNSView(_ view: Surface, context: Context) {
        view.update(trigger: trigger, fill: NSColor(colors.surface).cgColor, reduceMotion: reduceMotion)
    }

    final class Surface: NSView {
        private var trigger: Trigger

        init(trigger: Trigger) {
            self.trigger = trigger
            super.init(frame: .zero)
            wantsLayer = true
            layer?.opacity = 0
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillStartLiveResize() {
            super.viewWillStartLiveResize()
            layer?.removeAnimation(forKey: ShelfMotion.pageArrivalKey)
        }

        func update(trigger: Trigger, fill: CGColor, reduceMotion: Bool) {
            let changed = self.trigger != trigger
            self.trigger = trigger
            guard let layer else { return }
            if layer.backgroundColor != fill {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.backgroundColor = fill
                CATransaction.commit()
            }
            if reduceMotion {
                layer.removeAnimation(forKey: ShelfMotion.pageArrivalKey)
            } else if changed, window?.inLiveResize == false {
                ShelfMotion.fadePageArrival(on: layer)
            }
        }
    }
}

extension View {
    func shelfArrival(on trigger: some Equatable) -> some View {
        overlay {
            ShelfArrival(trigger: trigger)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
