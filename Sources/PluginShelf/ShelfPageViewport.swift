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
    var finder: Bool
    @Binding var warnings: Bool

    func makeNSView(context: Context) -> Viewport { Viewport() }

    func updateNSView(_ view: Viewport, context: Context) {
        let content = ShelfHostedPage(page: page, model: model, installers: installers, finder: finder,
                                     warnings: $warnings, locale: locale, direction: direction,
                                     motionOverride: motionOverride)
        view.present(content, installerPage: installerPage, surface: NSColor(colors.surface).cgColor, reduceMotion: reduceMotion)
    }

    final class Viewport: NSView {
        private var current: NSHostingView<ShelfHostedPage>?
        private var cached: [Page: NSHostingView<ShelfHostedPage>] = [:]
        private var cachedInstallerPage: ShelfPage?
        private let cover = CALayer()
        private static let fadeKey = "pageArrival"
        private var idleEviction: DispatchWorkItem?
        private var pressure: DispatchSourceMemoryPressure?
        private var scrollPositions: [ScrollRoute: [ScrollPosition]] = [:]
        private weak var sidebarItem: NSSplitViewItem?
        private var originalSidebarAnimation: Any?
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

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = true
            cover.opacity = 0
            cover.zPosition = 1
            cover.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            layer?.addSublayer(cover)
            let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
            pressure.setEventHandler { [weak self] in self?.discardInactivePages() }
            pressure.resume()
            self.pressure = pressure
        }

        required init?(coder: NSCoder) { nil }

        deinit {
            pressure?.cancel()
            idleEviction?.cancel()
        }

        fileprivate func present(_ content: ShelfHostedPage, installerPage: ShelfPage?, surface: CGColor, reduceMotion: Bool) {
            if self.reduceMotion != reduceMotion {
                self.reduceMotion = reduceMotion
                updateSidebarAnimation()
            }
            if reduceMotion { cover.removeAnimation(forKey: Self.fadeKey) }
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
                idleEviction?.cancel()
            }
            if let current, current.rootView.page == content.page {
                if let installerPage { cachedInstallerPage = installerPage }
                if current.rootView.preferencesDiffer(from: content) { current.rootView = content }
                return
            }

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
            let next: NSHostingView<ShelfHostedPage>
            let reused = cached[content.page] != nil
            if let existing = cached[content.page] {
                if existing.rootView.preferencesDiffer(from: content) { existing.rootView = content }
                next = existing
            } else {
                next = NSHostingView(rootView: content)
                next.sizingOptions = []
                next.frame = bounds
                cached[content.page] = next
                addSubview(next)
            }
            if next.frame != bounds { next.frame = bounds }
            next.isHidden = false
            current = next
            if !reused, let positions = scrollPositions[route], !positions.isEmpty {
                restore(positions, in: next)
            }
            idleEviction?.cancel()
            if cached.count > 1 {
                // Keep rapid back-and-forth navigation warm, then release its
                // hidden view graphs, tables, and rendering layers together.
                let eviction = DispatchWorkItem { [weak self] in self?.discardInactivePages() }
                idleEviction = eviction
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(700), execute: eviction)
            }

            if hadPage && !reduceMotion {
                let fade = CABasicAnimation(keyPath: #keyPath(CALayer.opacity))
                fade.fromValue = max(0.15, cover.presentation()?.opacity ?? 0)
                fade.toValue = 0
                fade.duration = 0.15
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                cover.add(fade, forKey: Self.fadeKey)
            }
        }

        override func layout() {
            super.layout()
            if sidebarItem == nil { updateSidebarAnimation() }
            // A parked page keeps its native table but only the active host
            // participates in window resize layout and drawing.
            if let current, current.frame != bounds { current.frame = bounds }
            if cover.frame != bounds {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                cover.frame = bounds
                CATransaction.commit()
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil, let sidebarItem {
                sidebarItem.animations["collapsed"] = originalSidebarAnimation
                self.sidebarItem = nil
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
            }
            guard let sidebarItem, appliedReduceMotion != reduceMotion else { return }
            appliedReduceMotion = reduceMotion
            if reduceMotion {
                sidebarItem.animations["collapsed"] = originalSidebarAnimation
            } else {
                let animation = CABasicAnimation()
                animation.duration = 0.18
                animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
                sidebarItem.animations["collapsed"] = animation
            }
        }

        private func discardInactivePages() {
            idleEviction?.cancel()
            idleEviction = nil
            let previousCount = cached.count
            if let current {
                for host in cached.values where host !== current { host.removeFromSuperview() }
                cached = [current.rootView.page: current]
            } else {
                for host in cached.values { host.removeFromSuperview() }
                cached.removeAll()
            }
            if previousCount - cached.count >= 2 {
                DispatchQueue.global(qos: .utility).async {
                    _ = malloc_zone_pressure_relief(nil, 8 * 1024 * 1024)
                }
            }
        }

        private func scrollViews(in view: NSView) -> [NSScrollView] {
            var scrolls: [NSScrollView] = []
            func visit(_ node: NSView) {
                guard !node.isHidden else { return }
                if let scroll = node as? NSScrollView, scroll.documentView != nil { scrolls.append(scroll) }
                for child in node.subviews { visit(child) }
            }
            visit(view)
            return scrolls
        }

        private func restore(_ positions: [ScrollPosition], in host: NSView) {
            DispatchQueue.main.async { [weak self, weak host] in
                guard let self, let host, host === self.current, host.window != nil else { return }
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
        VStack(alignment: .leading, spacing: 16) {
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
        .padding(.vertical, 16)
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
        case .inbox: return "将勾选的安装包移到「\(installers.folderName)」里的「安装包归档」。"
        case .archive: return "\(installers.folderName) / 安装包归档"
        case .history: return "按批次查看归档记录，或恢复到「\(installers.folderName)」。"
        }
    }
}
