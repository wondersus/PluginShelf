import AppKit
import QuartzCore

/// Serializes the window's native split transitions and coalesces repeated inputs.
@MainActor
final class ShelfSidebarToggle {
    static let duration: TimeInterval = 0.18

    private weak var controller: NSSplitViewController?
    private weak var sidebar: NSSplitViewItem?
    private var inFlight: Bool?
    private var requested: Bool?

    var reduceMotion = false

    func attach(to controller: NSSplitViewController, item: NSSplitViewItem) {
        self.controller = controller
        sidebar = item
    }

    func detach(from item: NSSplitViewItem?) {
        guard item === sidebar else { return }
        controller = nil
        sidebar = nil
        inFlight = nil
        requested = nil
    }

    func toggle() {
        guard let sidebar else { return }
        requested = !(requested ?? inFlight ?? sidebar.isCollapsed)
        applyRequest()
    }

    private func applyRequest() {
        guard inFlight == nil, let collapsed = requested, let sidebar, let controller else { return }
        requested = nil
        guard sidebar.isCollapsed != collapsed else { return }

        // An interrupted AppKit collapse can count the sidebar's width twice when
        // it opens again. Keep only the latest input for the next native transition.
        inFlight = collapsed
        let itemID = ObjectIdentifier(sidebar)
        let duration = reduceMotion ? NSAnimationContext.current.duration : Self.duration
        controller.toggleSidebar(nil)
        // AppKit lays the split out on the main run loop after dispatch.
        let finish = DispatchTime.now() + duration + 1.0 / 30
        DispatchQueue.main.asyncAfter(deadline: finish) { [weak self] in
            guard let self, self.sidebar.map(ObjectIdentifier.init) == itemID else { return }
            self.inFlight = nil
            self.applyRequest()
        }
    }
}
