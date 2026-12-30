import AppKit
import Darwin
import InstallerShelfWorkflow
import SwiftUI

struct ShelfPageViewport: NSViewRepresentable {
    @Environment(\.shelfColors) private var colors
    @Environment(\.shelfReduceMotion) private var reduceMotion
    @Environment(\.shelfMotionOverride) private var motionOverride
    @Environment(\.locale) private var locale
    @Environment(\.layoutDirection) private var direction

    let page: Page
    let installerPage: ShelfPage?
    let model: Model
    let installers: ShelfModel
    let sidebarToggle: ShelfSidebarToggle
    var finder: Bool
    @Binding var warnings: Bool

    func makeNSView(context: Context) -> Viewport { Viewport(sidebarToggle: sidebarToggle) }

    func updateNSView(_ view: Viewport, context: Context) {
        let content = ShelfHostedPage(page: page, model: model, installers: installers, finder: finder,
                                     warnings: $warnings, locale: locale, direction: direction,
                                     motionOverride: motionOverride)
        view.present(content, installerPage: installerPage, surface: NSColor(colors.surface).cgColor, reduceMotion: reduceMotion)
    }

    final class Viewport: NSView {
        private var current: NSHostingView<ShelfHostedPage>?
        private var cached: [Page: NSHostingView<ShelfHostedPage>] = [:]
        private var inactiveSince: [Page: DispatchTime] = [:]
        private var cachedInstallerPage: ShelfPage?
        private let cover = CALayer()
        private var inactiveEviction: DispatchWorkItem?
        private var inactiveDeadline: DispatchTime?
        private var needsAllocatorRelief = false
        private static let navigationBurst: DispatchTimeInterval = .milliseconds(700)
        private static let inactiveLifetime: DispatchTimeInterval = .seconds(5)
        private var pressure: DispatchSourceMemoryPressure?
        private var scrollPositions: [ScrollRoute: [ScrollPosition]] = [:]
        private var pendingScrollRestore: DispatchWorkItem?
        private weak var sidebarSplit: NSSplitView?
        private weak var sidebarItem: NSSplitViewItem?
        private var originalSidebarAnimation: Any?
        private let sidebarToggle: ShelfSidebarToggle
        private var frameObservations: [FrameObservation] = []
        private var reduceMotion = false
        private var appliedReduceMotion: Bool?

        private struct ScrollRoute: Hashable {
            let page: Page
            let installerPage: ShelfPage?
        }

        private struct ScrollPosition {
            let documentType: ObjectIdentifier
            let origin: CGPoint
        }

        private struct FrameObservation {
            weak var view: NSView?
            let wasPosting: Bool
        }

        init(sidebarToggle: ShelfSidebarToggle) {
            self.sidebarToggle = sidebarToggle
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = true
            cover.opacity = 0
            cover.zPosition = 1
            layer?.addSublayer(cover)
            let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
            pressure.setEventHandler { [weak self] in self?.discardInactivePages() }
            pressure.resume()
            self.pressure = pressure
        }

        required init?(coder: NSCoder) { nil }

        deinit {
            pressure?.cancel()
            inactiveEviction?.cancel()
            pendingScrollRestore?.cancel()
        }

        fileprivate func present(_ content: ShelfHostedPage, installerPage: ShelfPage?, surface: CGColor, reduceMotion: Bool) {
            if self.reduceMotion != reduceMotion {
                self.reduceMotion = reduceMotion
                updateSidebarAnimation()
            }
            if reduceMotion { cover.removeAnimation(forKey: ShelfMotion.pageArrivalKey) }
            if cover.backgroundColor != surface || layer?.backgroundColor != surface {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer?.backgroundColor = surface
                cover.backgroundColor = surface
                CATransaction.commit()
            }
            if let current,
               current.rootView.model !== content.model || current.rootView.installers !== content.installers {
                for host in cached.values { host.removeFromSuperview() }
                self.current = nil
                cached.removeAll()
                cachedInstallerPage = nil
                scrollPositions.removeAll()
                discardInactivePages()
            }
            if let current, current.rootView.page == content.page {
                if let installerPage, cachedInstallerPage != installerPage {
                    pendingScrollRestore?.cancel()
                    pendingScrollRestore = nil
                    cachedInstallerPage = installerPage
                }
                if current.rootView.preferencesDiffer(from: content) { current.rootView = content }
                return
            }

            pendingScrollRestore?.cancel()
            pendingScrollRestore = nil
            let hadPage = current != nil
            if let current {
                if let firstResponder = window?.firstResponder as? NSView, firstResponder.isDescendant(of: current) {
                    window?.makeFirstResponder(nil)
                }
                let oldPage = current.rootView.page
                let route = ScrollRoute(page: oldPage, installerPage: oldPage == .installers ? cachedInstallerPage : nil)
                scrollPositions[route] = scrollViews(in: current).compactMap { scroll in
                    scroll.documentView.map {
                        ScrollPosition(documentType: ObjectIdentifier(type(of: $0)), origin: scroll.contentView.bounds.origin)
                    }
                }
                current.isHidden = true
                inactiveSince[oldPage] = .now()
            }
            if let installerPage {
                // A tab switch queued alongside the main route can invalidate
                // the parked SwiftUI Table before it is made visible.
                if cachedInstallerPage != installerPage {
                    cached.removeValue(forKey: .installers)?.removeFromSuperview()
                    cachedInstallerPage = installerPage
                }
            }
            let route = ScrollRoute(page: content.page, installerPage: installerPage)
            let visibleBounds = visiblePageBounds
            let next: NSHostingView<ShelfHostedPage>
            let reused = cached[content.page] != nil
            if let existing = cached[content.page] {
                if existing.rootView.preferencesDiffer(from: content) { existing.rootView = content }
                next = existing
            } else {
                next = NSHostingView(rootView: content)
                next.sizingOptions = []
                next.frame = visibleBounds
                cached[content.page] = next
                addSubview(next)
            }
            layoutActivePage(next, in: visibleBounds)
            next.isHidden = false
            current = next
            inactiveSince[content.page] = nil
            scheduleInactiveEviction()
            if !reused, let positions = scrollPositions[route], !positions.isEmpty {
                restore(positions, in: next)
            }
            if hadPage, !reduceMotion, window?.inLiveResize == false,
               cover.animation(forKey: ShelfMotion.pageArrivalKey) == nil {
                updateCoverFrame(visibleBounds)
                ShelfMotion.fadePageArrival(on: cover)
            }
        }

        override func viewWillStartLiveResize() {
            super.viewWillStartLiveResize()
            cover.removeAnimation(forKey: ShelfMotion.pageArrivalKey)
        }

        override func layout() {
            super.layout()
            if sidebarItem == nil { updateSidebarAnimation() }
            syncVisiblePage()
        }

        @objc func togglePluginShelfSidebar(_ sender: Any?) {
            sidebarToggle.toggle()
        }

        @objc private func splitGeometryDidChange(_ notification: Notification) {
            syncVisiblePage()
        }

        private var visiblePageBounds: NSRect {
            guard let window, let content = window.contentView, sidebarSplit?.window === window else { return bounds }
            // In a narrow window SwiftUI can keep the previous detail width until the
            // native split animation has finished. Anchor to the actual content area.
            let windowBounds = convert(content.bounds, from: content)
            let left = max(bounds.minX, windowBounds.minX)
            let right = min(bounds.maxX, windowBounds.maxX)
            return NSRect(x: left, y: bounds.minY, width: max(0, right - left), height: bounds.height)
        }

        private func syncVisiblePage() {
            let visibleBounds = visiblePageBounds
            // A parked page keeps its native table but only the active host
            // participates in window resize layout and drawing.
            if let current { layoutActivePage(current, in: visibleBounds) }
            if cover.animation(forKey: ShelfMotion.pageArrivalKey) != nil { updateCoverFrame(visibleBounds) }
        }

        private func updateCoverFrame(_ frame: NSRect) {
            guard cover.frame != frame else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cover.frame = frame
            CATransaction.commit()
        }

        private func layoutActivePage(_ host: NSHostingView<ShelfHostedPage>, in nativeFrame: NSRect) {
            guard host.frame != nativeFrame else { return }
            if !reduceMotion, window?.inLiveResize == false, host.rootView.direction == .leftToRight,
               let split = sidebarSplit, split.isVertical, split.arrangedSubviews.count == 2,
               let item = sidebarItem, !item.isCollapsed,
               let detail = split.arrangedSubviews.last {
                let divider = split.dividerThickness
                let widthDifference = host.frame.width - nativeFrame.width
                let detailInset = detail.frame.minX - split.bounds.minX
                let tolerance = 0.25 / (window?.backingScaleFactor ?? 1)
                if divider > 0, divider < ShelfMetrics.margin, host.frame.height == nativeFrame.height,
                   abs(widthDifference - divider) <= tolerance, abs(detailInset - divider) <= tolerance {
                    // The splitter has appeared, but the leading pane is still zero-width.
                    // Move the active page within its clipped leading padding while keeping
                    // the trailing edge aligned. Resize normally once the pane starts moving.
                    let origin = CGPoint(x: nativeFrame.maxX - host.frame.width, y: nativeFrame.minY)
                    if host.frame.origin != origin { host.setFrameOrigin(origin) }
                    return
                }
            }
            host.frame = nativeFrame
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                pendingScrollRestore?.cancel()
                pendingScrollRestore = nil
                if let sidebarSplit {
                    NotificationCenter.default.removeObserver(self, name: NSSplitView.didResizeSubviewsNotification, object: sidebarSplit)
                }
                for observation in frameObservations {
                    guard let view = observation.view else { continue }
                    NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: view)
                    view.postsFrameChangedNotifications = observation.wasPosting
                }
                frameObservations.removeAll()
                sidebarItem?.animations["collapsed"] = originalSidebarAnimation
                sidebarToggle.detach(from: sidebarItem)
                sidebarItem = nil
                sidebarSplit = nil
                originalSidebarAnimation = nil
                appliedReduceMotion = nil
            }
        }

        private func updateSidebarAnimation() {
            if sidebarItem == nil {
                var ancestor = superview
                while let view = ancestor, !(view is NSSplitView) { ancestor = view.superview }
                var responder: NSResponder? = ancestor
                while let node = responder, !(node is NSSplitViewController) { responder = node.nextResponder }
                guard let controller = responder as? NSSplitViewController, controller.splitView === ancestor,
                      let item = controller.splitViewItems.first, item.behavior == .sidebar else { return }
                originalSidebarAnimation = item.animations["collapsed"]
                sidebarItem = item
                sidebarToggle.attach(to: controller, item: item)
                let split = controller.splitView
                sidebarSplit = split
                let center = NotificationCenter.default
                let selector = #selector(splitGeometryDidChange(_:))
                center.addObserver(self, selector: selector, name: NSSplitView.didResizeSubviewsNotification, object: split)
                // An enclosing SwiftUI view can recenter an oversized split without
                // changing the split's local frame or laying out this viewport again.
                var container: NSView? = self
                while let view = container {
                    frameObservations.append(FrameObservation(view: view, wasPosting: view.postsFrameChangedNotifications))
                    view.postsFrameChangedNotifications = true
                    center.addObserver(self, selector: selector, name: NSView.frameDidChangeNotification, object: view)
                    container = view === window?.contentView ? nil : view.superview
                }
            }
            guard let sidebarItem, appliedReduceMotion != reduceMotion else { return }
            appliedReduceMotion = reduceMotion
            sidebarToggle.reduceMotion = reduceMotion
            if reduceMotion {
                sidebarItem.animations["collapsed"] = originalSidebarAnimation
            } else {
                let animation = CABasicAnimation()
                animation.duration = ShelfSidebarToggle.duration
                animation.timingFunction = ShelfMotion.standardTiming
                sidebarItem.animations["collapsed"] = animation
            }
        }


        private func inactiveDeadlines() -> [(Page, DispatchTime)] {
            guard let recent = inactiveSince.max(by: { $0.value < $1.value }) else { return [] }
            let idle = recent.value + Self.navigationBurst
            // A reading pause keeps the previous page ready. Older pages only
            // stay attached during rapid navigation, with the same expiry cap.
            return inactiveSince.map { page, since in
                let expiry = since + Self.inactiveLifetime
                return (page, page == recent.key ? expiry : min(expiry, idle))
            }
        }

        private func scheduleInactiveEviction() {
            let deadline = inactiveDeadlines().map(\.1).min()
            guard deadline != inactiveDeadline else { return }
            inactiveEviction?.cancel()
            inactiveDeadline = deadline
            inactiveEviction = nil
            guard let deadline else { return }
            let work = DispatchWorkItem { [weak self] in self?.discardExpiredPages() }
            inactiveEviction = work
            DispatchQueue.main.asyncAfter(deadline: deadline, execute: work)
        }

        private func discardExpiredPages() {
            let now = DispatchTime.now()
            let previousCount = inactiveSince.count
            for (page, deadline) in inactiveDeadlines() where deadline <= now {
                cached.removeValue(forKey: page)?.removeFromSuperview()
                inactiveSince[page] = nil
            }
            relieveAllocatorWhenIdle(afterParking: previousCount)
            inactiveDeadline = nil
            inactiveEviction = nil
            scheduleInactiveEviction()
        }

        private func discardInactivePages() {
            inactiveSince.removeAll()
            scheduleInactiveEviction()
            let previousCount = cached.count
            if let current {
                for host in cached.values where host !== current { host.removeFromSuperview() }
                cached = [current.rootView.page: current]
            } else {
                for host in cached.values { host.removeFromSuperview() }
                cached.removeAll()
            }
            relieveAllocatorWhenIdle(afterParking: previousCount - cached.count)
        }

        private func relieveAllocatorWhenIdle(afterParking count: Int) {
            needsAllocatorRelief = needsAllocatorRelief || count >= 2
            guard needsAllocatorRelief, inactiveSince.isEmpty else { return }
            needsAllocatorRelief = false
            DispatchQueue.global(qos: .utility).async {
                _ = malloc_zone_pressure_relief(nil, 0)
            }
        }

        private func scrollViews(in view: NSView) -> [NSScrollView] {
            var scrolls: [NSScrollView] = []
            func visit(_ node: NSView) {
                // The table's enclosing scroll view is already recorded. Its reused cells do not hold page scroll positions.
                guard !node.isHidden, !(node is NSTableView) else { return }
                if let scroll = node as? NSScrollView, scroll.documentView != nil { scrolls.append(scroll) }
                for child in node.subviews { visit(child) }
            }
            visit(view)
            return scrolls
        }

        private func restore(_ positions: [ScrollPosition], in host: NSView) {
            let restore = DispatchWorkItem { [weak self, weak host] in
                guard let self, let host, host === self.current, host.window != nil else { return }
                self.pendingScrollRestore = nil
                host.layoutSubtreeIfNeeded()
                let scrolls = self.scrollViews(in: host)
                guard scrolls.count == positions.count else { return }
                for (scroll, position) in zip(scrolls, positions) {
                    guard let document = scroll.documentView,
                          ObjectIdentifier(type(of: document)) == position.documentType else { continue }
                    let clip = scroll.contentView
                    var proposed = clip.bounds
                    proposed.origin = position.origin
                    let origin = clip.constrainBoundsRect(proposed).origin
                    if clip.bounds.origin != origin {
                        clip.scroll(to: origin)
                        scroll.reflectScrolledClipView(clip)
                    }
                }
            }
            pendingScrollRestore = restore
            DispatchQueue.main.async(execute: restore)
        }

    }
}

private struct ShelfHostedPage: View {
    let page: Page
    let model: Model
    let installers: ShelfModel
    let finder: Bool
    @Binding var warnings: Bool
    let locale: Locale
    let direction: LayoutDirection
    let motionOverride: Bool?

    var body: some View {
        ShelfPageContent(page: page, finder: finder, warnings: $warnings)
            .shelfType(.body)
            .environment(model)
            .environmentObject(installers)
            .defaultAppStorage(model.defaults)
            .environment(\.locale, locale)
            .environment(\.layoutDirection, direction)
            .environment(\.shelfMotionOverride, motionOverride)
    }

    func preferencesDiffer(from other: Self) -> Bool {
        locale != other.locale || direction != other.direction || motionOverride != other.motionOverride
            || (page == .vault && finder != other.finder)
    }
}

private struct ShelfPageContent: View {
    @Environment(Model.self) private var model
    @Environment(\.shelfColors) private var colors
    let page: Page
    let finder: Bool
    @Binding var warnings: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: ShelfMetrics.gap) {
            if page == .installers {
                InstallerPageHeading()
            } else {
                HStack(spacing: 8) {
                    ShelfHeading(title: page.rawValue, subtitle: subtitle)
                    if page == .library {
                        HostVisibilityControls().disabled(model.busy != nil || !model.inventoryReady)
                    }
                }
            }
            Group {
                switch page {
                case .library: LibraryView()
                case .receipts: ReceiptView()
                case .vault: HistoryView(finder: finder)
                case .snapshots: SnapshotView()
                case .installers: InstallerManagementView()
                }
            }
            .frame(maxHeight: .infinity)
            .disabled(page != .installers && model.busy != nil)

            if page != .installers {
                let count = model.warnings.count
                if count > 0 {
                    Button("查看 \(count) 条扫描提示", systemImage: "exclamationmark.triangle") {
                        warnings = true
                    }.buttonStyle(ShelfButtonStyle(.quiet, compact: true))
                }
            }
        }
        .padding(.horizontal, ShelfMetrics.margin)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(colors.surface)
        .tint(colors.primary)
    }

    private var subtitle: String? {
        switch page {
        case .library:
            guard model.inventoryReady else { return "正在读取插件目录" }
            let count = model.inventory.plugins.count
            let formats = Set(model.inventory.plugins.lazy.map(\.format)).count
            return "\(count) 个插件文件 · \(formats) 种格式"
        case .receipts: return "按安装包检查插件、独立程序与关联文件"
        case .vault: return "恢复停用项、撤销目录整理或处理暂存文件"
        case .snapshots: return "查看安装前后新增、移除和变更的插件"
        case .installers: return nil
        }
    }
}

private struct InstallerPageHeading: View {
    @EnvironmentObject private var installers: ShelfModel

    var body: some View {
        ShelfHeading(title: Page.installers.rawValue, subtitle: subtitle)
    }

    private var subtitle: String {
        switch installers.page {
        case .inbox:
            if installers.format != .audioPlugins {
                if installers.scope == .kept { return "已保留的项目不会被勾选，可在详情中重新纳入整理。" }
                if installers.format == .iso && installers.scope != .ready {
                    return "ISO 映像默认不勾选。核对内容后，可逐项勾选或按 ⌘A 全选。"
                }
                if installers.scope == .review { return "核对识别依据后，可逐项勾选或按 ⌘A 全选。" }
                if installers.scope == .pending && installers.count(in: .review) > 0 {
                    return installers.count(in: .ready) == 0
                        ? "这些项目都需要确认。核对后，可逐项勾选或按 ⌘A 全选。"
                        : "⌘A 只补选可归档项。如需包含待确认项，请在底栏全选。"
                }
            }
            return "勾选项目后，可归档或移到废纸篓。"
        case .archive: return "已归档的安装包可恢复到「\(installers.folderName)」。"
        case .history: return "查看整理记录，或恢复仍在归档中的项目。"
        }
    }
}
