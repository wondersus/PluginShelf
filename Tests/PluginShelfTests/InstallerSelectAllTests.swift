import AppKit
import InstallerShelfCore
import InstallerShelfWorkflow
import SwiftUI
import Testing
@testable import PluginShelf

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func installerSelectAllWorksFromFooterWindowAndEditMenu() async throws {
    let app = NSApplication.shared
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let paths = ShelfLocations(downloads: root.appendingPathComponent("Downloads"),
                               stateDirectory: root.appendingPathComponent("State"))
    try fm.createDirectory(at: paths.downloads, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    for name in ["Studio.iso", "Other.ISO", "Setup.pkg"] {
        try Data(name.utf8).write(to: paths.downloads.appendingPathComponent(name))
    }
    let files = ShelfModel(store: ShelfStore(locations: paths))
    try #require(await files.readSnapshot())
    files.chooseCategory(.iso)
    let host = NSHostingView(rootView: InstallerManagementView().environmentObject(files))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 655, height: 530),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.center()
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }

    func list(_ view: NSView) -> NSTableView? {
        if let table = view as? NSTableView, table.accessibilityLabel() == "待整理安装包" { return table }
        return view.subviews.lazy.compactMap(list).first
    }
    func sendA(repeated: Bool = false) throws {
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "a", charactersIgnoringModifiers: "a", isARepeat: repeated, keyCode: 0))
        app.sendEvent(key)
    }
    func settle() async throws {
        try await Task.sleep(for: .milliseconds(180))
        host.layoutSubtreeIfNeeded()
    }
    try await settle()
    let table = try #require(list(host))
    try #require(table.numberOfRows == 2 && files.checkedItems.isEmpty)
    let cursor = files.selectedItemID
    try #require(window.makeFirstResponder(nil))
    try sendA(repeated: true)
    #expect(files.checkedItems.isEmpty)
    try sendA()
    try sendA()
    try #require(files.visibleCheckedCount == 2 && files.selectedItemID == cursor)
    try await settle()
    try await pressFixtureButton("取消全选", in: window)
    try await settle()
    try #require(files.checkedItems.isEmpty)
    try #require(window.makeFirstResponder(table))
    let item = NSMenuItem(title: "全选", action: #selector(NSTableView.selectAll(_:)), keyEquivalent: "a")
    try #require(table.validateUserInterfaceItem(item))
    table.selectAll(item)
    try #require(files.visibleCheckedCount == 2)
    files.toggleAll(files.visibleItems)
    files.scope = .review
    try await settle()
    try await pressFixtureButton("全选待确认项", in: window)
    try await settle()
    #expect(files.visibleCheckedCount == 2)
    files.toggleAll(files.visibleItems)
    files.clearFilters()
    try await settle()
    try #require(files.checkedItems.map(\.name) == ["Setup.pkg"])
    try #require(window.makeFirstResponder(nil))
    let mixedCursor = files.selectedItemID
    try sendA()
    try #require(files.visibleCheckedCount == 3 && files.selectedItemID == mixedCursor)
    let revision = files.fileContentRevision
    try sendA()
    #expect(files.fileContentRevision == revision && files.visibleCheckedCount == 3)
    try await settle()
    try await pressFixtureButton("取消全选", in: window)
    try await settle()
    try #require(files.checkedItems.isEmpty)
    let mixedTable = try #require(list(host))
    try #require(window.makeFirstResponder(mixedTable))
    mixedTable.selectAll(item)
    try #require(files.visibleCheckedCount == 3)
    files.checkVisible(.toggle)
    try await settle()
    try await pressFixtureButton("全选可归档项", in: window)
    try await settle()
    try #require(files.checkedItems.map(\.name) == ["Setup.pkg"])
    try await pressFixtureButton("全选（含待确认）", in: window)
    try await settle()
    #expect(files.visibleCheckedCount == 3)
    #expect(files.snapshot?.history.isEmpty == true && files.trashRequest == nil)
}
