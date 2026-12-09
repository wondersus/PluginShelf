import AppKit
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
        private var reduceMotion = false
        private weak var nativeSplit: NSSplitView?
        private weak var nativeSidebar: NSSplitViewItem?
        private var sidebarCollapsed: Bool?
        private var revealedSidebarWidth: CGFloat = 0
        private var sidebarResize: SidebarResize?
        private var sidebarResizeDeadline: DispatchWorkItem?

        private struct SidebarResize {
            let splitSize: CGSize
            let hostWidth: CGFloat
            let sidebarWidth: CGFloat
        }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = true
            cover.opacity = 0
            cover.zPosition = 1
            cover.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            layer?.addSublayer(cover)
        }

        required init?(coder: NSCoder) { nil }

        fileprivate func present(_ content: ShelfHostedPage, installerPage: ShelfPage?, surface: CGColor, reduceMotion: Bool) {
            if self.reduceMotion != reduceMotion {
                self.reduceMotion = reduceMotion
                if reduceMotion { finishSidebarResize() }
                needsLayout = true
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
            let next: NSHostingView<ShelfHostedPage>
            if let existing = cached[content.page] {
                if existing.rootView.preferencesDiffer(from: content) { existing.rootView = content }
                next = existing
            } else {
                next = NSHostingView(rootView: content)
                next.sizingOptions = []
                next.frame = hostedFrame
                cached[content.page] = next
                addSubview(next)
            }
            if next.frame != hostedFrame { next.frame = hostedFrame }
            next.isHidden = false
            current = next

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
            trackSidebarResize()
            // A parked page keeps its native table but only the active host
            // participates in window resize layout and drawing.
            if let current, current.frame != hostedFrame { current.frame = hostedFrame }
            if cover.frame != bounds {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                cover.frame = bounds
                CATransaction.commit()
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            nativeSplit = nil
            nativeSidebar = nil
            sidebarCollapsed = nil
            revealedSidebarWidth = 0
            finishSidebarResize()
        }

        private var hostedFrame: NSRect {
            var frame = bounds
            if let sidebarResize { frame.size.width = sidebarResize.hostWidth }
            return frame
        }

        private func trackSidebarResize() {
            if nativeSplit == nil {
                // Find the public AppKit controller behind the system split view.
                var ancestor = superview
                while let view = ancestor, !(view is NSSplitView) { ancestor = view.superview }
                if let split = ancestor as? NSSplitView, split.arrangedSubviews.count == 2 {
                    var responder: NSResponder? = split
                    while let node = responder, !(node is NSSplitViewController) { responder = node.nextResponder }
                    if let controller = responder as? NSSplitViewController, controller.splitView === split {
                        nativeSplit = split
                        nativeSidebar = controller.splitViewItems.first
                    }
                }
            }
            guard let split = nativeSplit, let item = nativeSidebar,
                  let sidebar = split.arrangedSubviews.first else { return }

            let targetCollapsed = item.isCollapsed
            let visuallyCollapsed = split.isSubviewCollapsed(sidebar)
            let sidebarWidth = sidebar.frame.width
            let previousTarget = sidebarCollapsed
            sidebarCollapsed = targetCollapsed

            // AppKit also flags the descendant views as live-resizing during
            // the sidebar's own animation. Only the window flag means the
            // user is resizing the window itself.
            if reduceMotion || window?.inLiveResize == true ||
                (sidebarResize.map { $0.splitSize != split.bounds.size } ?? false) {
                finishSidebarResize()
                revealedSidebarWidth = sidebarWidth
                return
            }

            if let previousTarget, previousTarget != targetCollapsed {
                finishSidebarResize()
                if !visuallyCollapsed, revealedSidebarWidth > 0,
                   targetCollapsed || sidebarWidth < revealedSidebarWidth - 0.5 {
                    // The system animates the split geometry. Keep one wide live
                    // detail layout underneath the moving viewport's clip.
                    let wideWidth = bounds.width + sidebarWidth + split.dividerThickness
                    sidebarResize = SidebarResize(splitSize: split.bounds.size,
                                                  hostWidth: wideWidth,
                                                  sidebarWidth: revealedSidebarWidth)
                    let deadline = DispatchWorkItem { [weak self] in
                        self?.finishSidebarResize()
                        self?.needsLayout = true
                    }
                    sidebarResizeDeadline = deadline
                    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(450), execute: deadline)
                }
            }

            if let sidebarResize {
                let arrived = targetCollapsed ? visuallyCollapsed :
                    !visuallyCollapsed && sidebarWidth >= sidebarResize.sidebarWidth - 0.5
                if arrived { finishSidebarResize() }
            }
            if sidebarResize == nil { revealedSidebarWidth = sidebarWidth }
        }

        private func finishSidebarResize() {
            sidebarResizeDeadline?.cancel()
            sidebarResizeDeadline = nil
            sidebarResize = nil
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
