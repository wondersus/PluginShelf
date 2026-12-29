import AppKit
import InstallerShelfCore
import InstallerShelfWorkflow
import SwiftUI
import Testing
@testable import PluginShelf
@testable import RackCore

@MainActor
private func waitForTable(_ label: String, in host: NSView, ready: (NSTableView) -> Bool) async throws -> NSTableView {
    func find(_ view: NSView) -> NSTableView? {
        guard !view.isHidden else { return nil }
        if let table = view as? NSTableView, table.accessibilityLabel() == label { return table }
        return view.subviews.lazy.compactMap(find).first
    }
    let deadline = ContinuousClock.now + .seconds(5)
    repeat {
        host.layoutSubtreeIfNeeded()
        if let table = find(host), ready(table) { return table }
        try await Task.sleep(for: .milliseconds(10))
    } while ContinuousClock.now < deadline
    let table = try #require(find(host), "缺少表格 \(label)")
    try #require(ready(table), "\(label) 选中行 \(table.selectedRow)，可见范围 \(table.visibleRect)，列宽 \(table.tableColumns.map(\.width))")
    return table
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func installerTableKeepsChecksAndColumnOrderAcrossReuseAndPageChanges() async throws {
    let size = NSSize(width: 1190, height: 740)
    _ = NSApplication.shared
    let fm = FileManager.default
    let physical = try #require(realpath(fm.temporaryDirectory.path, nil))
    defer { free(physical) }
    let root = URL(fileURLWithPath: String(cString: physical)).appendingPathComponent(UUID().uuidString)
    let locations = ShelfLocations(downloads: root.appendingPathComponent("Downloads"),
                                   stateDirectory: root.appendingPathComponent("State"))
    try fm.createDirectory(at: locations.archive, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    // Equal counts exercise page switches that cannot be detected by row count alone.
    for index in 0..<32 {
        let suffix = index == 1 ? "iso" : "dmg"
        try Data([1]).write(to: locations.downloads.appendingPathComponent("Inbox \(index).\(suffix)"))
        try Data([2]).write(to: locations.archive.appendingPathComponent("Archive \(index).dmg"))
    }
    let suite = "test.PluginShelf.table." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: ShelfPreference.libraryInspector)
    defaults.set(true, forKey: ShelfPreference.installerInspector)
    let files = ShelfModel(store: ShelfStore(locations: locations))
    _ = await files.readSnapshot()
    try #require(files.visibleRows.count == 32 && files.snapshot?.archived.count == 32)
    let layout = Layout(user: root.appendingPathComponent("User"), system: root.appendingPathComponent("System"),
                        applications: root.appendingPathComponent("Apps"), store: root.appendingPathComponent("Vault"))
    let model = Model(layout: layout, defaults: defaults)
    model.inventory.plugins = [Plugin(path: root.appendingPathComponent("Plate.vst3").path, name: "Plate", format: .vst3,
                                      scope: "当前用户", version: "1", bundleID: "test.plate", modified: Date(), link: false)]
    model.inventoryReady = true
    model.receiptReady = true
    model.page = .installers
    let host = NSHostingView(rootView: MainView().environment(model).environmentObject(files).defaultAppStorage(defaults))
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable],
                          backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.center()
    window.orderFront(nil)
    defer {
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }
    window.makeKey()
    @MainActor func checkbox(_ table: NSTableView, _ row: Int) -> NSButton? {
        guard let column = table.tableColumns.firstIndex(where: { $0.title == "勾选" && !$0.isHidden }),
              let cell = table.view(atColumn: column, row: row, makeIfNecessary: false) else { return nil }
        return cell.subviews.compactMap { $0 as? NSButton }.first
    }
    let inbox = "待整理安装包"
    let table = try await waitForTable(inbox, in: host) { $0.selectedRow == 0 && checkbox($0, 0) != nil }
    let first = try #require(files.visibleRows.first?.item)
    let button = try #require(checkbox(table, 0))
    try #require(button.state == .on && files.isChecked(first))
    try #require(button.isEnabled)
    // Avoid spinning a nested AppKit event loop inside the Swift Testing runner.
    button.setNextState()
    let delivered = button.sendAction(button.action, to: button.target)
    try #require(delivered)
    try #require(!files.isChecked(first))

    let last = files.visibleRows.count - 1
    files.fileSort.order = .reverse
    let sorted = try await waitForTable(inbox, in: host) { $0.selectedRow == last }
    #expect(sorted.visibleRect.intersects(sorted.rect(ofRow: last)))
    for row in [0, last] {
        sorted.scrollRowToVisible(row)
        let visible = try await waitForTable(inbox, in: host) {
            $0.visibleRect.intersects($0.rect(ofRow: row)) && checkbox($0, row) != nil
        }
        let check = try #require(checkbox(visible, row))
        let item = files.visibleRows[row].item
        #expect(check.accessibilityLabel() == "归档 \(item.name)")
        #expect(check.state == (item.id == first.id ? .off : .on))
    }

    let format = try #require(sorted.tableColumns.firstIndex { $0.title == "格式" })
    let name = try #require(sorted.tableColumns.firstIndex { $0.title == "名称" })
    let width = sorted.tableColumns[format].width + 24
    sorted.tableColumns[format].width = width
    sorted.moveColumn(format, toColumn: name)
    let order = sorted.tableColumns.map(\.title)
    try #require(order[name] == "格式")
    for (page, label) in [(ShelfPage.archive, "已归档安装包"), (.inbox, inbox)] {
        files.page = page
        let current = try await waitForTable(label, in: host) { table in
            let row = table.selectedRow
            return files.visibleRows.indices.contains(row) && files.selectedItemID == files.visibleRows[row].id
                && table.visibleRect.intersects(table.rect(ofRow: row))
        }
        let visible = current.tableColumns.filter { !$0.isHidden }
        #expect(visible.map(\.title) == order.filter { page == .inbox || $0 != "勾选" })
        let column = try #require(visible.first { $0.title == "格式" })
        #expect(abs(column.width - width) < 1)
        if page == .archive {
            current.scrollRowToVisible(last)
            _ = try await waitForTable(label, in: host) { $0.visibleRect.intersects($0.rect(ofRow: last)) }
        }
    }

    let check = try #require(sorted.tableColumns.firstIndex { $0.title == "勾选" })
    sorted.moveColumn(check, toColumn: 2)
    let rearranged = sorted.tableColumns.map(\.title)
    files.page = .archive
    _ = try await waitForTable("已归档安装包", in: host) { !$0.tableColumns.contains { $0.title == "勾选" } }
    files.page = .inbox
    let back = try await waitForTable(inbox, in: host) { $0.selectedRow == 0 }
    #expect(back.tableColumns.map(\.title) == rearranged)

    // Reopen the library after shrinking the same window, as when checking details beside a long list.
    window.setContentSize(NSSize(width: 890, height: 560))
    _ = try await waitForTable("待整理安装包", in: host) { $0.selectedRow == 0 && $0.visibleRect.width > 0 && $0.visibleRect.width < 470 }
    model.page = .library
    _ = try await waitForTable("插件库", in: host) { table in
        let columns = table.tableColumns.indices.filter { !table.tableColumns[$0].isHidden }
        let viewport = table.visibleRect
        guard viewport.width > 0, viewport.width < 510,
              columns.map({ table.tableColumns[$0].title }) == ["插件", "厂商", "类型", "格式"] else { return false }
        return columns.allSatisfy { index in
            let rect = table.rect(ofColumn: index)
            return rect.width > 0 && rect.minX >= viewport.minX - 1 && rect.maxX <= viewport.maxX + 1
        }
    }
}
