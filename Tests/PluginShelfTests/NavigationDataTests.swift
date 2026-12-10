import AppKit
import Foundation
import InstallerShelfCore
import InstallerShelfWorkflow
import SwiftUI
import Testing
@testable import PluginShelf
@testable import RackCore

@MainActor @Test
func snapshotPreparationPublishesOnlyTheCurrentComparison() async throws {
    let model = Model()
    let original = navigationPlugin(path: "/Fixture/original.vst3")
    let newest = navigationPlugin(path: "/Fixture/newest.vst3")
    let olderInventory = (0..<6_000).map { navigationPlugin(path: "/Fixture/Old \($0).vst3") }

    model.inventory.plugins = olderInventory
    model.baseline = Snapshot([original])
    model.baseline = Snapshot(olderInventory)
    model.inventory.plugins = [newest]
    model.baseline = Snapshot([original])

    // Synchronous workflow consumers can still read the current comparison.
    let expected = [newest.path, original.path].sorted()
    #expect(model.differences.map(\.path) == expected)
    try await waitForNavigationData("The snapshot comparison did not finish.") {
        model.preparedSnapshotDifferences != nil
    }
    #expect(model.preparedSnapshotDifferences?.map(\.path) == expected)

    model.inventory.plugins = olderInventory
    model.baseline = nil
    try await Task.sleep(for: .milliseconds(40))
    #expect(model.preparedSnapshotDifferences?.isEmpty == true)
}

@MainActor @Test
func receiptDiscoveryPublishesAReadyCatalogWithReceiptDates() async throws {
    let user = URL(fileURLWithPath: "/PluginShelf/Test/Library")
    let layout = Layout(user: user)
    let path = layout.root(.vst3, user: true).appendingPathComponent("Echo.vst3").path
    let date = Date(timeIntervalSince1970: 1_795_824_000)
    let reader = Receipts(query: { arguments in
        let plist: Any
        switch arguments.first {
        case "--pkgs-plist": plist = ["org.pluginshelf.test.echo"]
        case "--pkg-info-plist":
            plist = ["volume": "/", "install-location": user.path, "install-time": date.timeIntervalSince1970]
        case "--files": return Data("Audio/Plug-Ins/VST3/Echo.vst3/Contents/Info.plist".utf8)
        default: throw CocoaError(.fileReadUnknown)
        }
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    })
    let model = Model(layout: layout, receiptReader: reader)
    model.inventory.plugins = [navigationPlugin(path: path)]
    model.catalogOrder = .newest
    let previous = model.catalogIndex
    #expect(model.visibleCatalog.first?.receiptDate == nil)

    model.loadReceipts()
    try #require(model.scanningReceipts)
    try await waitForNavigationData("Receipt discovery did not finish.") { !model.scanningReceipts }
    try #require(model.receiptReady, "Receipt discovery failed. \(model.message ?? "No error message")")
    let prepared = try #require(model.cachedCatalog)
    #expect(prepared !== previous)
    #expect(model.receiptDates == [path: date])
    #expect(model.visibleCatalog.first?.receiptDate == date)
}

@MainActor @Test
func catalogSelectionFollowsTheCurrentFilterAndSort() {
    let model = Model()
    let keep = (0..<40).map { navigationPlugin(path: "/Fixture/Keep \($0).vst3") }
    let hidden = navigationPlugin(path: "/Fixture/Hidden.vst3")
    model.inventory.plugins = keep + [hidden]
    model.query = "Keep"
    model.selected = [keep[2].id, keep[10].id, hidden.id, "/Fixture/Missing.vst3"]

    #expect(model.chosen.map(\.id) == [keep[2].id, keep[10].id])
    model.catalogSort.order = .reverse
    #expect(model.chosen.map(\.id) == [keep[10].id, keep[2].id])
    model.query = "Hidden"
    #expect(model.chosen.map(\.id) == [hidden.id])
    model.selected = []
    #expect(model.chosen.isEmpty)
}

@MainActor @Test
func batchProtectionKeepsAncestorDescendantAndLiteralPathSemantics() throws {
    let suite = "test.PluginShelf.protection." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let old = ["/Fixture/音频", "/Fixture/Résumé/Plugin.vst3", "/Fixture/Case"]
    defaults.set(old, forKey: "protectedPaths")
    let model = Model(defaults: defaults)

    #expect(model.locked("/Fixture"))
    #expect(model.locked("/Fixture/音频"))
    #expect(model.locked("/Fixture/音频/Plugin.vst3"))
    #expect(model.locked("/Fixture/Re\u{301}sume\u{301}"))
    #expect(!model.locked("/Fixture/音频扩展"))
    #expect(!model.locked("/Fixture/case"))
    model.protect(old, add: false)
    #expect(!model.locked("/Fixture"))
    #expect(!model.locked("/Fixture/音频/Plugin.vst3"))
    model.protect(["/"], add: true)
    #expect(model.locked("/Another/Plugin.vst3"))
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func libraryKeepsSelectionAndScrollPositionAfterIdlePageEviction() async throws {
    _ = NSApplication.shared
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent("PluginShelf-page-eviction-" + UUID().uuidString)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    let suite = "test.PluginShelf.page-eviction." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(false, forKey: "shelfInspector")

    let layout = Layout(user: root.appendingPathComponent("UserLibrary"), system: root.appendingPathComponent("SystemLibrary"),
                        applications: root.appendingPathComponent("Applications"), store: root.appendingPathComponent("State"))
    let model = Model(layout: layout, defaults: defaults, receiptReader: Receipts(query: { _ in Data() }))
    let plugins = (0..<240).map { navigationPlugin(path: root.appendingPathComponent("Fixture \($0).vst3").path) }
    model.inventory.plugins = plugins
    model.inventoryReady = true
    model.baseline = Snapshot(Array(plugins.prefix(1)))
    model.receipts = [Receipt(id: "org.pluginshelf.eviction.fixture", version: "1.0", date: nil, base: "/", plugins: [plugins[0].path])]
    model.receiptReady = true
    let store = ShelfStore(locations: ShelfLocations(downloads: root, stateDirectory: root.appendingPathComponent("Installers")))
    let host = NSHostingView(rootView: MainView().environment(model).environmentObject(ShelfModel(store: store))
        .defaultAppStorage(defaults).environment(\.shelfMotionOverride, true))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 720),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }

    func descendant<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        (view as? T) ?? view.subviews.lazy.compactMap { descendant(type, in: $0) }.first
    }

    func tables(in view: NSView) -> [NSTableView] {
        if let table = view as? NSTableView { return [table] }
        return view.subviews.flatMap { tables(in: $0) }
    }

    func visibleTable(rows: Int) -> NSTableView? {
        tables(in: host).first { $0.numberOfRows == rows && !$0.isHiddenOrHasHiddenAncestor }
    }

    try await waitForNavigationData("The library table did not appear.") { visibleTable(rows: plugins.count) != nil }
    let viewport = try #require(descendant(ShelfPageViewport.Viewport.self, in: host))
    let row = 120
    let selected = try #require(model.visibleCatalog.dropFirst(row).first?.id)
    let indexes = IndexSet(integer: row)
    let original = try #require(visibleTable(rows: plugins.count))
    let scroll = try #require(original.enclosingScrollView)
    original.selectRowIndexes(indexes, byExtendingSelection: false)
    try await waitForNavigationData("The native row selection did not reach the model.") { model.selected == [selected] }
    original.scrollRowToVisible(row)
    let origin = scroll.contentView.bounds.origin
    try #require(origin.y > 0)

    model.page = .receipts
    try await waitForNavigationData("The receipt table did not appear.") { visibleTable(rows: 1) != nil }
    try await Task.sleep(for: .milliseconds(900))
    #expect(tables(in: viewport).contains { $0 === original && $0.isHiddenOrHasHiddenAncestor })

    model.page = .library
    try await waitForNavigationData("The library table did not return.") { visibleTable(rows: plugins.count) != nil }
    #expect(visibleTable(rows: plugins.count) === original)
    #expect(scroll.contentView.bounds.origin == origin)
    #expect(original.selectedRowIndexes == indexes)

    model.page = .receipts
    try await waitForNavigationData("The receipt table did not return.") { visibleTable(rows: 1) != nil }
    let receiptTable = try #require(visibleTable(rows: 1))
    model.page = .snapshots
    try await waitForNavigationData("The comparison table did not appear.") { visibleTable(rows: plugins.count - 1) != nil }
    try await Task.sleep(for: .milliseconds(900))
    #expect(original.window == nil)
    #expect(tables(in: viewport).contains { $0 === receiptTable && $0.isHiddenOrHasHiddenAncestor })
    #expect(viewport.subviews.count == 2)

    model.page = .library
    try await waitForNavigationData("The evicted library table did not rebuild.") { visibleTable(rows: plugins.count) != nil }
    let restored = try #require(visibleTable(rows: plugins.count))
    #expect(restored !== original)
    let clip = try #require(restored.enclosingScrollView?.contentView)
    // Restoration waits one main-queue turn for the rebuilt table to lay out.
    try await Task.sleep(for: .milliseconds(80))
    #expect(clip.bounds.origin == origin)
    #expect(restored.selectedRowIndexes == indexes)
    #expect(model.selected == [selected])
}

@MainActor
private func waitForNavigationData(_ timeout: Comment, _ ready: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(20)
    while !ready() && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    try #require(ready(), timeout)
}

private func navigationPlugin(path: String) -> Plugin {
    Plugin(path: path, name: (path as NSString).lastPathComponent, format: .vst3, scope: "当前用户",
           version: "1.0", bundleID: "org.pluginshelf.fixture", modified: .distantPast, link: false)
}
