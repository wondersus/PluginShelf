import AppKit
import InstallerShelfCore
import InstallerShelfWorkflow
import SwiftUI
import Testing
@testable import PluginShelf

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func installerFileListKeyCommandsRespectFocusAndEligibility() async throws {
    let application = NSApplication.shared
    let manager = FileManager.default
    let fixture = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let downloads = fixture.appendingPathComponent("Downloads", isDirectory: true)
    try manager.createDirectory(at: downloads, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: fixture) }

    let names = ["A Keyboard.pkg", "B Keyboard.pkg", "Other Installer.pkg", "Retained Keyboard.pkg", "Studio Keyboard.ISO"]
    let urls = names.map { downloads.appendingPathComponent($0) }
    for file in urls { try Data(file.lastPathComponent.utf8).write(to: file) }
    let archiveName = "Previously Archived.pkg"
    let archiveContents = Data("fixture archive".utf8)
    try archiveContents.write(to: downloads.appendingPathComponent(archiveName))
    let store = ShelfStore(locations: ShelfLocations(downloads: downloads,
                                                     stateDirectory: fixture.appendingPathComponent("State")))
    let initial = try await store.snapshot()
    let itemToRetain = try #require(initial.downloads.first { $0.name == names[3] })
    try await store.setRetained(true, item: itemToRetain)
    let itemToArchive = try #require(initial.downloads.first { $0.name == archiveName })
    let batchID = try #require(try await store.archive([itemToArchive]).batchID)

    let model = ShelfModel(store: store)
    _ = await model.readSnapshot()
    model.order = .name
    let candidates = try #require(model.snapshot?.downloads)
    for item in candidates { model.setChecked(false, for: item) }
    let first = try #require(candidates.first { $0.name == names[0] })
    let second = try #require(candidates.first { $0.name == names[1] })
    let excluded = try #require(candidates.first { $0.name == names[2] })
    let retained = try #require(candidates.first { $0.name == names[3] && $0.isRetained })
    let review = try #require(candidates.first { $0.name == names[4] && $0.needsReview })

    let suite = "test.PluginShelf.installerKeys." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let host = NSHostingView(rootView: InstallerManagementView().environmentObject(model).defaultAppStorage(defaults))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 970, height: 620),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer {
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        window.close()
    }

    func installerTable(in view: NSView) -> NSTableView? {
        guard !view.isHidden else { return nil }
        if let table = view as? NSTableView, table.tableColumns.contains(where: { $0.title == "名称" }) { return table }
        return view.subviews.lazy.compactMap(installerTable).first
    }

    func send(_ keyCode: UInt16, _ text: String, modifiers: NSEvent.ModifierFlags = [],
              repeatKey: Bool = false, to target: NSWindow? = nil) throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: (target ?? window).windowNumber, context: nil,
                                                 characters: text, charactersIgnoringModifiers: text,
                                                 isARepeat: repeatKey, keyCode: keyCode))
        // Use the real application dispatch so native key equivalents and local monitors have their normal entry point.
        application.sendEvent(event)
    }

    let table = try await waitForInstallerKeyboard("四项待整理结果") {
        installerTable(in: host).flatMap { $0.numberOfRows == 4 ? $0 : nil }
    }
    try #require(window.makeFirstResponder(table))
    table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    #expect(model.visibleFileIDs == Array(names.prefix(3)) + [names[4]])
    try send(125, "\u{f701}")
    _ = try await waitForInstallerKeyboard("方向键移到第二行") {
        table.selectedRow == 1 && model.selectedItemID == second.id ? true : nil
    }

    try send(49, " ")
    #expect(model.isChecked(second) && !model.isChecked(first))
    try send(49, " ", repeatKey: true)
    #expect(model.isChecked(second))
    try send(49, " ")
    #expect(!model.isChecked(second))

    model.query = "Keyboard"
    let filtered = try await waitForInstallerKeyboard("筛选后的两个可归档项和待确认 ISO") {
        installerTable(in: host).flatMap { $0.numberOfRows == 3 ? $0 : nil }
    }
    try #require(window.makeFirstResponder(filtered))
    try send(0, "a", modifiers: .command)
    #expect(Set(model.checkedItems.map(\.id)) == [first.id, second.id, review.id])
    try send(0, "a", modifiers: .command)
    #expect(Set(model.checkedItems.map(\.id)) == [first.id, second.id, review.id])
    #expect(!model.isChecked(excluded) && !model.isChecked(retained))
    filtered.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
    _ = try await waitForInstallerKeyboard("选中待确认 ISO") { model.selectedItemID == names[4] ? true : nil }
    try send(49, " ")
    #expect(model.checkedItems.map(\.name) == [first.name, second.name])
    try send(0, "a", modifiers: .command)
    #expect(model.checkedItems.map(\.name) == [first.name, second.name, names[4]])
    try send(49, " ")
    #expect(model.checkedItems.map(\.name) == [first.name, second.name])

    model.setChecked(false, for: first)
    model.focusSearch()
    let editor = try await waitForInstallerKeyboard("搜索框原生编辑器") { window.firstResponder as? NSTextView }
    editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
    try send(49, " ")
    _ = try await waitForInstallerKeyboard("搜索框接收空格") { editor.string == "Keyboard " ? true : nil }
    // Swift Testing has no application Edit menu. Supply its native command so
    // the event must pass the table's local monitor to reach the field editor.
    do {
        let previousMenu = application.mainMenu
        let menu = NSMenu()
        let edit = NSMenu(title: "编辑")
        menu.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a").target = editor
        application.mainMenu = menu
        defer { application.mainMenu = previousMenu }
        try send(0, "a", modifiers: .command)
    }
    #expect(editor.selectedRange() == NSRange(location: 0, length: editor.string.utf16.count))
    #expect(!model.isChecked(review))
    try send(51, "\u{7f}", modifiers: .command)
    #expect(model.trashRequest == nil)
    #expect(!model.isChecked(first) && model.isChecked(second))

    model.query = "Keyboard"
    let focusedTable = try await waitForInstallerKeyboard("恢复筛选后的安装包列表") {
        installerTable(in: host).flatMap { $0.numberOfRows == 3 ? $0 : nil }
    }
    focusedTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    try #require(window.makeFirstResponder(focusedTable))
    try send(51, "\u{7f}", modifiers: .command)
    let sheet = try await waitForInstallerKeyboard("废纸篓确认工作表") { window.attachedSheet }
    let request = try #require(model.trashRequest)
    #expect(request.source == .downloads && request.items.map(\.id) == [first.id])
    #expect(urls.allSatisfy { manager.fileExists(atPath: $0.path) })
    try send(53, "\u{1b}", to: sheet)
    _ = try await waitForInstallerKeyboard("Esc 关闭确认并取消") {
        window.attachedSheet == nil && model.trashRequest == nil ? true : nil
    }
    #expect(urls.allSatisfy { manager.fileExists(atPath: $0.path) })

    model.page = .archive
    let archive = try await waitForInstallerKeyboard("已归档文件列表") {
        installerTable(in: host).flatMap { $0.numberOfRows == 1 ? $0 : nil }
    }
    archive.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    try #require(window.makeFirstResponder(archive))
    try send(51, "\u{7f}", modifiers: .command)
    let archiveSheet = try await waitForInstallerKeyboard("已归档文件废纸篓确认") { window.attachedSheet }
    let archivalRequest = try #require(model.trashRequest)
    #expect(archivalRequest.source == .archive && archivalRequest.items.map(\.name) == [archiveName])
    try send(53, "\u{1b}", to: archiveSheet)
    _ = try await waitForInstallerKeyboard("Esc 取消已归档文件废纸篓操作") {
        window.attachedSheet == nil && model.trashRequest == nil ? true : nil
    }
    let archiveURL = model.locations.archive.appendingPathComponent(archiveName)
    #expect(try Data(contentsOf: archiveURL) == archiveContents)
    #expect(model.snapshot?.history.map(\.id) == [batchID])
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func installerFileCopyPublishesAFileURLToAnIsolatedPasteboard() throws {
    let pasteboard = NSPasteboard(name: .init(rawValue: "test.PluginShelf.fileCopy." + UUID().uuidString))
    defer { pasteboard.releaseGlobally() }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("合成安装包 Set.pkg")
    try #require(copyInstallerFile(file, to: pasteboard))
    let payload = try #require(pasteboard.string(forType: .fileURL))
    #expect(URL(string: payload) == file)
}

@MainActor
private func waitForInstallerKeyboard<Value>(_ message: String, _ condition: () -> Value?) async throws -> Value {
    let deadline = ContinuousClock.now + .seconds(5)
    repeat {
        if let value = condition() { return value }
        try await Task.sleep(for: .milliseconds(20))
    } while ContinuousClock.now < deadline
    return try #require(condition(), "\(message)")
}
