import AppKit
import InstallerShelfCore
import InstallerShelfWorkflow
import QuartzCore
import SwiftUI
@testable import PluginShelf
@testable import RackCore

@main
@MainActor
private enum SidebarRevealBenchmark {
    static func main() {
        do {
            let app = NSApplication.shared
            app.setActivationPolicy(.regular)
            let probe = try SidebarRevealProbe(arguments: CommandLine.arguments)
            app.delegate = probe
            withExtendedLifetime(probe) { app.run() }
        } catch {
            fail(error)
        }
    }
}

private func fail(_ error: Error) -> Never {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(EXIT_FAILURE)
}

@MainActor
private final class SidebarRevealProbe: NSObject, NSApplicationDelegate, NSToolbarDelegate {
    private struct Action: Codable {
        let opening: Bool
        let input: Double
        let dispatchMs: Double
        let end: Double
        let initialWidth: Double
        let finalWidth: Double
        let control: String
    }

    private struct Tick: Codable {
        let callback: Double
        let displayTime: Double
        let refreshInterval: Double
        let collapsed: Bool
        let sidebarWidth: Double
        let detailLeading: Double
        let presentationDetailLeading: Double?
        let hostedPageWidth: Double
        let viewportWidth: Double
        let detailWidth: Double
        let viewportRightEdgeOffset: Double
        let hostedRightEdgeOffset: Double
        let windowWidth: Double
    }

    private struct Reversal: Codable {
        let input: Double
        let reversed: Double
        let end: Double
    }

    private struct Result: Codable {
        let actions: [Action]
        let ticks: [Tick]
        let windowWidth: Double
        let windowHeight: Double
        let reduceMotion: Bool
        let motionOverride: Bool?
        let plugInCount: Int
        let compactWindowWidth: Double
        let compactContentWidth: Double
        let reversal: Reversal
        let compactActions: [Action]
        let compactReversal: Reversal
    }

    private let defaults: UserDefaults
    private let model: Model
    private let installers: ShelfModel
    private let suite: String
    private let rounds: Int
    private let output: URL
    private let motionOverride = ProcessInfo.processInfo.environment["PLUGIN_SHELF_SIDEBAR_REDUCE_MOTION"] == "1"
        ? true : nil
    private var window: NSWindow?
    private weak var split: NSSplitView?
    private weak var splitController: NSSplitViewController?
    private weak var viewport: ShelfPageViewport.Viewport?
    private weak var hostedPage: NSView?
    private var actions: [Action] = []
    private var ticks: [Tick] = []

    init(arguments: [String]) throws {
        guard arguments.count == 4, let rounds = Int(arguments[2]), rounds > 0 else {
            throw ShelfError("Expected a fixture directory, toggle count, and output path.")
        }
        self.rounds = rounds
        output = URL(fileURLWithPath: arguments[3])
        let root = URL(fileURLWithPath: arguments[1], isDirectory: true)
        suite = "PluginShelf.SidebarRevealBenchmark." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else {
            throw ShelfError("Could not create test preferences.")
        }
        self.defaults = defaults
        let layout = Layout(user: root.appendingPathComponent("User"), system: root.appendingPathComponent("System"),
                            applications: root.appendingPathComponent("Apps"), store: root.appendingPathComponent("State"))
        model = Model(layout: layout, defaults: defaults)
        let date = Date(timeIntervalSince1970: 1_760_000_000)
        model.inventory.plugins = (0..<3_600).map { index in
            let format = Format.allCases[index % Format.allCases.count]
            let name = ["Compressor", "Delay", "Reverb", "Keys"][index % 4] + " \(index)"
            return Plugin(path: "/Benchmark/\(name).\(format.suffix)", name: name, format: format, scope: "当前用户",
                          version: "1.0", bundleID: "test.sidebar.\(index)", modified: date, link: false)
        }
        model.inventoryReady = true
        model.receiptReady = true
        let downloads = root.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        installers = ShelfModel(store: ShelfStore(locations: .init(downloads: downloads,
                                        stateDirectory: root.appendingPathComponent("Installers"))), defaults: defaults)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do {
                try await run()
                NSApp.terminate(nil)
            } catch {
                fail(error)
            }
        }
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.toggleSidebar] }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.toggleSidebar] }

    private func run() async throws {
        let root = NSHostingView(rootView: MainView()
            .environment(model)
            .environmentObject(installers)
            .defaultAppStorage(defaults)
            .environment(\.locale, Locale(identifier: "zh_CN"))
            .environment(\.shelfMotionOverride, motionOverride)
            .frame(minWidth: 890, minHeight: 560)
            .shelfAppearance(.dark))
        // Match the minimum-size constraints of the app's SwiftUI Window scene.
        root.sizingOptions = .minSize
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1395, height: 710),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        self.window = window
        window.isReleasedWhenClosed = false
        window.title = "PluginShelf sidebar benchmark"
        window.appearance = NSAppearance(named: .darkAqua)
        window.toolbarStyle = .unified
        window.contentView = root
        let toolbar = NSToolbar(identifier: "PluginShelf.SidebarRevealBenchmark")
        toolbar.delegate = self
        window.toolbar = toolbar
        window.setFrame(NSRect(origin: .zero, size: NSSize(width: 1395, height: 710)), display: false)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        try await Task.sleep(for: .milliseconds(500))
        guard let navigation = navigationSplit(in: root), let controller = splitController(for: navigation),
              let detail = navigation.arrangedSubviews.last,
              let viewport = pageViewport(in: detail),
              let hostedPage = viewport.subviews.first(where: { !$0.isHidden }) else {
            throw ShelfError("Cannot find the primary AppKit split view and hosted page in the benchmark window.")
        }
        split = navigation
        splitController = controller
        self.viewport = viewport
        self.hostedPage = hostedPage
        let link = window.displayLink(target: self, selector: #selector(frame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        defer {
            link.invalidate()
            window.close()
            defaults.removePersistentDomain(forName: suite)
        }
        try await Task.sleep(for: .milliseconds(280))
        guard ticks.count >= 5, let start = ticks.last else {
            throw ShelfError("The window received no display callbacks.")
        }
        if start.collapsed {
            _ = try await toggle(in: window, opening: true)
        }
        for _ in 0..<rounds {
            actions.append(try await toggle(in: window, opening: false))
            actions.append(try await toggle(in: window, opening: true))
        }
        guard model.page == .library, let last = ticks.last, !last.collapsed, last.sidebarWidth > 120 else {
            throw ShelfError("Sidebar toggling did not preserve the library route and open state.")
        }
        let measuredSize = window.frame.size
        let reversal = try await reverseSidebar(in: window)
        let compact = try await checkCompactWindow(window, viewport: viewport, hostedPage: hostedPage,
                                                   openWidth: last.sidebarWidth)
        let result = Result(actions: actions, ticks: ticks, windowWidth: measuredSize.width,
                            windowHeight: measuredSize.height,
                            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                            motionOverride: motionOverride, plugInCount: model.inventory.plugins.count,
                            compactWindowWidth: root.bounds.width, compactContentWidth: hostedPage.frame.width,
                            reversal: reversal,
                            compactActions: compact.actions, compactReversal: compact.reversal)
        try JSONEncoder().encode(result).write(to: output, options: .atomic)
    }

    private func checkCompactWindow(_ window: NSWindow, viewport: ShelfPageViewport.Viewport,
                                    hostedPage: NSView, openWidth: Double) async throws -> (actions: [Action], reversal: Reversal) {
        let selected = Set(model.inventory.plugins.prefix(1).map(\.path))
        model.selected = selected
        window.setContentSize(NSSize(width: 890, height: 560))
        try await Task.sleep(for: .milliseconds(200))
        let resizedWidth = window.frame.width
        let close = try await toggle(in: window, opening: false)
        let closedWidth = window.frame.width
        let open = try await toggle(in: window, opening: true)
        let openedWidth = window.frame.width
        let reversal = try await reverseSidebar(in: window)
        guard let settled = ticks.last, let contentWidth = window.contentView?.bounds.width else {
            throw ShelfError("The compact window did not report its final sidebar and content geometry.")
        }
        let compactWidths = ticks.lazy.filter { $0.callback >= close.input }.map(\.windowWidth)
        let maxWidthDeviation = compactWidths.map { abs($0 - 890) }.max() ?? .infinity
        guard !settled.collapsed, abs(settled.sidebarWidth - openWidth) <= 1, abs(contentWidth - 890) <= 1,
              maxWidthDeviation <= 1,
              abs(hostedPage.frame.width - viewport.bounds.width) <= 1,
              model.page == .library, model.selected == selected, hostedPage.superview === viewport else {
            throw ShelfError("""
                Compact sidebar state after reversal: collapsed=\(settled.collapsed), sidebar=\(settled.sidebarWidth) (wide=\(openWidth)), window=\(contentWidth) (expected=890), page=\(model.page.rawValue), selectionPreserved=\(model.selected == selected), pane=\(hostedPage.frame.width), viewport=\(viewport.bounds.width), paneAttached=\(hostedPage.superview === viewport). Window widths after resize/close/open: \(resizedWidth)/\(closedWidth)/\(openedWidth), maximum deviation=\(maxWidthDeviation), minimum=\(window.contentMinSize.width).
                """)
        }
        model.focusLibrarySearch()
        try await Task.sleep(for: .milliseconds(220))
        guard window.firstResponder is NSTextView else {
            throw ShelfError("The library could not focus its search after reversing the sidebar.")
        }
        return ([close, open], reversal)
    }

    private func reverseSidebar(in window: NSWindow) async throws -> Reversal {
        let started = CACurrentMediaTime()
        _ = try dispatchToggle(in: window)
        try await Task.sleep(for: .milliseconds(75))
        let reversed = CACurrentMediaTime()
        _ = try dispatchToggle(in: window)
        try await Task.sleep(for: .milliseconds(850))
        guard let settled = ticks.last, settled.callback >= reversed, !settled.collapsed else {
            throw ShelfError("The sidebar did not finish opening after the reversal.")
        }
        return Reversal(input: started, reversed: reversed, end: settled.callback)
    }

    private func navigationSplit(in view: NSView) -> NSSplitView? {
        if let split = view as? NSSplitView, split.isVertical && split.arrangedSubviews.count == 2 {
            return split
        }
        return view.subviews.lazy.compactMap(navigationSplit(in:)).first
    }

    private func splitController(for split: NSSplitView) -> NSSplitViewController? {
        var responder: NSResponder? = split
        while let node = responder {
            if let controller = node as? NSSplitViewController, controller.splitView === split { return controller }
            responder = node.nextResponder
        }
        return nil
    }

    private func pageViewport(in view: NSView) -> ShelfPageViewport.Viewport? {
        if let viewport = view as? ShelfPageViewport.Viewport { return viewport }
        return view.subviews.lazy.compactMap(pageViewport(in:)).first
    }

    @objc private func frame(_ link: CADisplayLink) {
        guard let split, let sidebar = split.arrangedSubviews.first, let detail = split.arrangedSubviews.last,
              let viewport, let hostedPage, let content = window?.contentView else { return }
        let collapsed = split.isSubviewCollapsed(sidebar)
        ticks.append(Tick(callback: CACurrentMediaTime(), displayTime: link.timestamp,
                          refreshInterval: link.targetTimestamp - link.timestamp, collapsed: collapsed,
                          sidebarWidth: collapsed ? 0 : sidebar.frame.width,
                          detailLeading: detail.frame.minX,
                          presentationDetailLeading: detail.layer?.presentation().map { Double($0.frame.minX) },
                          hostedPageWidth: hostedPage.frame.width,
                          viewportWidth: viewport.bounds.width,
                          detailWidth: detail.frame.width,
                          viewportRightEdgeOffset: viewport.convert(viewport.bounds, to: content).maxX - content.bounds.maxX,
                          hostedRightEdgeOffset: hostedPage.convert(hostedPage.bounds, to: content).maxX - content.bounds.maxX,
                          windowWidth: content.bounds.width))
    }

    private func toggle(in window: NSWindow, opening: Bool) async throws -> Action {
        guard let previous = ticks.last, previous.collapsed == opening else {
            throw ShelfError("The sidebar was not in the expected state before toggling.")
        }
        let began = CACurrentMediaTime()
        let control = try dispatchToggle(in: window)
        let dispatch = (CACurrentMediaTime() - began) * 1_000
        try await Task.sleep(for: .milliseconds(850))
        guard let settled = ticks.last, settled.callback >= began, settled.collapsed != opening,
              opening ? settled.sidebarWidth > 120 : settled.sidebarWidth == 0 else {
            throw ShelfError("The sidebar did not finish \(opening ? "opening" : "closing").")
        }
        return Action(opening: opening, input: began, dispatchMs: dispatch, end: settled.callback,
                      initialWidth: previous.sidebarWidth, finalWidth: settled.sidebarWidth, control: control)
    }

    private func dispatchToggle(in window: NSWindow) throws -> String {
        let coordinatorAction = NSSelectorFromString("togglePluginShelfSidebar:")
        if let viewport, viewport.responds(to: coordinatorAction),
           NSApp.sendAction(coordinatorAction, to: viewport, from: nil) {
            return "PluginShelf toolbar and menu action"
        }
        let items = window.toolbar?.items ?? []
        let toolbarItem = items.first { $0.itemIdentifier == .toggleSidebar }
            ?? items.first { $0.action == #selector(NSSplitViewController.toggleSidebar(_:)) }
        if let item = toolbarItem, item.isEnabled, let toolbarAction = item.action,
           NSApp.sendAction(toolbarAction, to: item.target, from: item) {
            return item.itemIdentifier.rawValue
        }
        if let splitController,
           NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: splitController, from: nil) {
            return "NSSplitViewController.toggleSidebar"
        }
        throw ShelfError("The native sidebar toggle action was not delivered.")
    }
}
