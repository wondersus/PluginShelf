import AppKit
import InstallerShelfCore
import InstallerShelfWorkflow
import SwiftUI
import Testing
import Vision
@testable import PluginShelf
@testable import RackCore

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func installerNavigationAndActionsInSameWindow() async throws {
    _ = NSApplication.shared
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let downloads = root.appendingPathComponent("Downloads")
    try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let file = downloads.appendingPathComponent("Keyboard Kit.pkg")
    try Data("fixture".utf8).write(to: file)
    let larger = downloads.appendingPathComponent("Extra Installer.dmg")
    try Data(repeating: 42, count: 320).write(to: larger)
    let installers = ShelfModel(store: ShelfStore(locations: ShelfLocations(downloads: downloads, stateDirectory: root.appendingPathComponent("State"))))
    let suite = "test.PluginShelf.nativeNavigation." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let physical = try #require(realpath(root.path, nil))
    defer { free(physical) }
    let fixture = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
    let layout = Layout(user: fixture.appendingPathComponent("User Library"),
                        system: fixture.appendingPathComponent("Library"),
                        applications: fixture.appendingPathComponent("Applications"),
                        store: fixture.appendingPathComponent("Plugin State"))
    let plugins = Model(layout: layout, defaults: defaults)
    for (name, format, version) in [("Button 2", Format.clap, "2.2"), ("Button 10", .vst3, Plugin.unknownVersion)] {
        plugins.inventory.plugins.append(Plugin(path: "/" + name, name: name, format: format, scope: "当前用户",
                                                version: version, bundleID: name, modified: Date(), link: false))
    }
    let listedDate = try #require(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 4, day: 2)))
    plugins.receiptDates["/Button 2"] = listedDate
    plugins.selected = ["/Button 2"]
    plugins.inventoryReady = true
    plugins.receiptReady = true
    let host = NSHostingView(rootView: MainView().environmentObject(plugins).environmentObject(installers)
        .defaultAppStorage(defaults).environment(\.locale, Locale(identifier: "zh_CN")))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1190, height: 740),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(350))
    #expect(installers.snapshot == nil)
    func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
    func clickHeader(_ title: String) async throws -> NSTableView {
        let tables = views(host).compactMap { $0 as? NSTableView }
        let table = try #require(tables.first { $0.headerView != nil && $0.tableColumns.contains { $0.title == title } },
                                 "表头 \(title)，窗口中的列 \(tables.map { $0.tableColumns.map(\.title) })")
        let index = try #require(table.tableColumns.firstIndex { $0.title == title })
        let header = try #require(table.headerView)
        let buttons = try #require(header.accessibilityChildren())
        try #require(buttons.indices.contains(index))
        let cell = try #require(buttons[index] as? NSObject)
        if cell.responds(to: NSSelectorFromString("accessibilityPerformPress")) {
            let pressed = (cell as AnyObject).accessibilityPerformPress()
            try #require(pressed == true)
        } else {
            // AppKit 15 exposes table header presses through the original accessibility action API.
            let action = NSSelectorFromString("accessibilityPerformAction:")
            try #require(cell.responds(to: action))
            _ = cell.perform(action, with: NSAccessibility.Action.press.rawValue)
        }
        try await Task.sleep(for: .milliseconds(150))
        return table
    }
    let catalogTable = try await clickHeader("插件")
    #expect(plugins.catalogSort.order == .reverse && plugins.visibleCatalog.first?.plugin.name == "Button 10")
    _ = try await clickHeader("插件")
    #expect(plugins.catalogSort.order == .forward && plugins.visibleCatalog.first?.plugin.name == "Button 2")
    _ = try await clickHeader("格式")
    #expect(plugins.catalogOrder == .format && plugins.selected == ["/Button 2"])
    #expect(!catalogTable.sortDescriptors.isEmpty)
    _ = try await clickHeader("版本")
    let versionDirection = plugins.catalogSort.order
    #expect(plugins.catalogOrder == .version && plugins.visibleCatalog.map(\.id) == ["/Button 2", "/Button 10"])
    _ = try await clickHeader("版本")
    #expect(plugins.catalogSort.order != versionDirection && plugins.visibleCatalog.map(\.id) == ["/Button 2", "/Button 10"])
    let pluginSearch = try #require(views(host).compactMap { $0 as? NSTextField }.first { $0.isEditable })
    try #require(window.makeFirstResponder(pluginSearch))
    let pluginSearchEditor = try #require(pluginSearch.currentEditor() as? NSTextView)
    pluginSearchEditor.insertText("格式：CLAP", replacementRange: pluginSearchEditor.selectedRange())
    try await Task.sleep(for: .milliseconds(250))
    #expect(plugins.query == "格式：CLAP" && catalogTable.numberOfRows == 1)
    #expect(plugins.chosen.map(\.id) == ["/Button 2"])
    let dateStyle = Date.FormatStyle(date: .numeric, time: .omitted, locale: Locale(identifier: "zh_CN"))
    let dateQuery = "日期：" + listedDate.formatted(dateStyle)
    pluginSearchEditor.insertText(dateQuery, replacementRange: NSRange(location: 0, length: (pluginSearchEditor.string as NSString).length))
    try await Task.sleep(for: .milliseconds(250))
    #expect(plugins.query == dateQuery && catalogTable.numberOfRows == 1)
    #expect(plugins.chosen.map(\.id) == ["/Button 2"])
    plugins.clearSearch()
    try await Task.sleep(for: .milliseconds(150))
    let tables = views(host).compactMap { $0 as? NSTableView }
    let sidebar = try #require(tables.first { $0.numberOfRows == 7 })
    let libraryRow = sidebar.selectedRow
    try #require(libraryRow >= 0)
    sidebar.selectRowIndexes(IndexSet(integer: libraryRow + 2), byExtendingSelection: false)
    try await Task.sleep(for: .milliseconds(450))
    #expect(plugins.page == .installers)
    let extra = try #require(installers.snapshot?.downloads.first { $0.name == larger.lastPathComponent })
    #expect(InstallerStorageWarning(installers.snapshot) == nil)
    installers.setChecked(false, for: extra)
    installers.selectedItemID = file.lastPathComponent
    _ = try await clickHeader("大小")
    let firstDirection = installers.fileSort.order
    let firstNames = installers.visibleItems.map(\.name)
    _ = try await clickHeader("大小")
    #expect(installers.order == .largest && installers.fileSort.order != firstDirection)
    #expect(installers.visibleItems.map(\.name) == Array(firstNames.reversed()))
    #expect(installers.selectedItemID == file.lastPathComponent && installers.checkedItems.map(\.name) == [file.lastPathComponent])
    func press(suffix: String, in target: NSWindow? = nil) throws {
        try pressFixtureButton(suffix, in: target ?? window)
    }
    func waitForRecognitionSheet() async throws -> NSWindow {
        let end = ContinuousClock.now + .seconds(20)
        while (window.attachedSheet == nil || installers.busy != nil) && ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(30))
        }
        try #require(installers.busy == nil)
        return try #require(window.attachedSheet)
    }
    // Introduce a named installer and a neutral plug-in bundle after the initial page scan.
    let named = downloads.appendingPathComponent("FabFilter Pro-Q 4.pkg")
    try Data("opaque".utf8).write(to: named)
    let bundle = downloads.appendingPathComponent("Keys.clap/Contents/MacOS")
    try fm.createDirectory(at: bundle, withIntermediateDirectories: true)
    try Data("fixture".utf8).write(to: bundle.appendingPathComponent("Keys"))
    try press(suffix: "键识别插件安装包")
    let sheet = try await waitForRecognitionSheet()
    let report = try #require(installers.recognitionReport)
    #expect(report.phase == .complete && report.groups[.confirmed]?.first?.item.name == "Keys.clap")
    #expect(report.groups[.possible]?.first?.item.name == named.lastPathComponent)
    try await Task.sleep(for: .milliseconds(300))
    try press(suffix: "全选已确认", in: sheet)
    #expect(installers.selectedPlugins(in: report).map(\.name) == ["Keys.clap"])
    try await Task.sleep(for: .milliseconds(200))
    try press(suffix: "取消全选已确认", in: sheet)
    #expect(installers.selectedPlugins(in: report).isEmpty)
    try await Task.sleep(for: .milliseconds(200))
    try press(suffix: "疑似 1", in: sheet)
    try press(suffix: "完成", in: sheet)
    try await Task.sleep(for: .milliseconds(350))
    #expect(window.attachedSheet == nil && installers.recognitionReport == nil)
    let newItem = try #require(installers.snapshot?.downloads.first { $0.name == named.lastPathComponent })
    installers.setChecked(false, for: newItem)
    try await Task.sleep(for: .milliseconds(150))
    try press(suffix: "归档 1 项")
    try await Task.sleep(for: .milliseconds(400))
    #expect(!fm.fileExists(atPath: file.path))
    let archiveNotice = try #require(installers.notice)
    try #require(archiveNotice.batchID != nil)
    try press(suffix: "已归档")
    try await Task.sleep(for: .milliseconds(250))
    _ = try await clickHeader("格式")
    #expect(installers.page == .archive && installers.order == .format)
    try press(suffix: "整理记录")
    try await Task.sleep(for: .milliseconds(300))
    #expect(installers.page == .history && plugins.page == .installers)
    let historyTable = try await clickHeader("归档项目")
    let direction = try #require(historyTable.sortDescriptors.first).ascending
    _ = try await clickHeader("归档项目")
    #expect(historyTable.sortDescriptors.first?.ascending != direction)

    func verifyArchiveWarning(_ title: String, messageContains text: String) async throws {
        try #require(await installers.readSnapshot())
        #expect(!installers.archiveExists && installers.snapshot?.history.count == 1)
        for page in [ShelfPage.history, .archive] {
            if installers.page != page { try press(suffix: page.rawValue) }
            try await Task.sleep(for: .milliseconds(250))
            try #require(installers.page == page)
            if page == .archive {
                let labels = try textCandidates(in: host).map(\.string).joined().filter { !$0.isWhitespace }
                #expect(!labels.contains("归档为空") && !labels.contains("0项结果"), "归档不可用时的窗口文字 \(labels)")
            }
            try press(suffix: title)
            try await Task.sleep(for: .milliseconds(250))
            let issueSheet = try #require(window.attachedSheet)
            let archiveIssue = try #require(installers.presentedIssues)
            #expect(archiveIssue.title == title)
            #expect(archiveIssue.issues.first?.message.contains(text) == true)
            try press(suffix: "完成", in: issueSheet)
            try await Task.sleep(for: .milliseconds(250))
            #expect(window.attachedSheet == nil)
        }
        try press(suffix: "整理记录")
        try await Task.sleep(for: .milliseconds(250))
        try #require(installers.page == .history)
    }

    let archive = downloads.appendingPathComponent(ShelfLocations.archiveName, isDirectory: false)
    let savedArchive = root.appendingPathComponent("Archive Backup", isDirectory: true)
    try fm.moveItem(at: archive, to: savedArchive)
    try await verifyArchiveWarning("找不到归档文件夹", messageContains: "移回管理目录")
    try press(suffix: "销本次")
    try await Task.sleep(for: .milliseconds(350))
    #expect(installers.notice?.id == archiveNotice.id && installers.busy == nil)
    try press(suffix: "键识别插件安装包")
    let incompleteSheet = try await waitForRecognitionSheet()
    try await Task.sleep(for: .milliseconds(250))
    let scanned = try #require(installers.recognitionReport)
    #expect(scanned.archiveWarning?.contains(ShelfLocations.archiveName) == true)
    let content = try #require(incompleteSheet.contentView)
    let text = try textCandidates(in: content).map(\.string).joined().filter { !$0.isWhitespace }
    #expect(text.contains("已检查可读取的项目") && text.contains("找不到归档文件夹"), "识别结果窗口文字 \(text)")
    try press(suffix: "完成", in: incompleteSheet)
    try await Task.sleep(for: .milliseconds(250))
    #expect(window.attachedSheet == nil)
    try Data("fixture conflict".utf8).write(to: archive)
    try await verifyArchiveWarning("归档文件夹不可用", messageContains: "普通文件夹")
    try fm.removeItem(at: archive)
    try fm.moveItem(at: savedArchive, to: archive)
    let archivedFile = archive.appendingPathComponent(file.lastPathComponent)
    let savedFile = root.appendingPathComponent("Saved Original.pkg")
    try fm.moveItem(at: archivedFile, to: savedFile)
    try Data("replacement".utf8).write(to: archivedFile)
    try #require(await installers.readSnapshot())
    let replacement = try #require(installers.snapshot?.archived.first { $0.name == file.lastPathComponent })
    #expect(installers.archiveExists && replacement.origin == nil)
    try await Task.sleep(for: .milliseconds(250))
    try press(suffix: "销本次")
    try await Task.sleep(for: .milliseconds(350))
    #expect(installers.notice?.id == archiveNotice.id && installers.busy == nil)
    try fm.removeItem(at: archivedFile)
    try fm.moveItem(at: savedFile, to: archivedFile)
    try #require(await installers.readSnapshot())
    try await Task.sleep(for: .milliseconds(250))

    try press(suffix: "销本批")
    try await Task.sleep(for: .milliseconds(350))
    #expect(try Data(contentsOf: file) == Data("fixture".utf8))
    try fm.removeItem(at: archive)
    try #require(await installers.readSnapshot())
    #expect(installers.snapshot?.history.first?.entries.allSatisfy(\.isRestored) == true)
    #expect(InstallerStorageWarning(installers.snapshot) == nil)

    try await Task.sleep(for: .milliseconds(250))
    try press(suffix: "已归档")
    try await Task.sleep(for: .milliseconds(250))
    try #require(installers.page == .archive)
    let emptyArchive = try textCandidates(in: host).map(\.string).joined().filter { !$0.isWhitespace }
    #expect(emptyArchive.contains("归档为空"), "实际空归档的窗口文字 \(emptyArchive)")
    try press(suffix: "待整理")
    try await Task.sleep(for: .milliseconds(250))
    installers.setChecked(true, for: extra)
    try await Task.sleep(for: .milliseconds(150))
    try #require(Set(installers.checkedItems.map(\.name)) == [file.lastPathComponent, larger.lastPathComponent])
    try press(suffix: "归档 2 项")
    try await Task.sleep(for: .milliseconds(400))
    let partialBatch = try #require(installers.notice?.batchID)
    try #require(!fm.fileExists(atPath: file.path) && !fm.fileExists(atPath: larger.path))
    let parkedInstaller = root.appendingPathComponent("Parked Extra Installer.dmg")
    try fm.moveItem(at: archive.appendingPathComponent(larger.lastPathComponent), to: parkedInstaller)
    try #require(await installers.readSnapshot())
    try await Task.sleep(for: .milliseconds(250))
    try press(suffix: "销本次")
    try await Task.sleep(for: .milliseconds(350))
    #expect(installers.notice?.title == "已恢复 1 项" && installers.notice?.issues.isEmpty == true)
    #expect(try Data(contentsOf: file) == Data("fixture".utf8))
    #expect(try Data(contentsOf: parkedInstaller) == Data(repeating: 42, count: 320))
    #expect(installers.snapshot?.history.first { $0.id == partialBatch }?.entries.filter(\.isRestored).count == 1)
    try press(suffix: "整理记录")
    try await Task.sleep(for: .milliseconds(250))
    #expect(installers.page == .history)

    let custom = root.appendingPathComponent("Studio Library", isDirectory: true)
    try fm.createDirectory(at: custom, withIntermediateDirectories: false)
    try Data("fixture".utf8).write(to: custom.appendingPathComponent("Custom.pkg"))
    // AppKit owns the panel UI in a separate process. Run the real chooser and cancel it inside its modal loop.
    var visited = false
    let deadline = Date().addingTimeInterval(5)
    let timer = Timer(timeInterval: 0.1, repeats: true) { timer in
        MainActor.assumeIsolated {
            if let panel = NSApp.modalWindow as? NSOpenPanel {
                visited = true
                #expect(panel.canChooseDirectories && !panel.canChooseFiles && !panel.allowsMultipleSelection)
                timer.invalidate()
                panel.cancel(nil)
            } else if Date() > deadline {
                timer.invalidate()
                NSApp.abortModal()
            }
        }
    }
    RunLoop.main.add(timer, forMode: .modalPanel)
    defer { timer.invalidate() }
    try press(suffix: "选择文件夹")
    try #require(visited && installers.isDefaultFolder && installers.page == .history)
    installers.chooseFolder(custom)
    let folderDeadline = ContinuousClock.now + .seconds(8)
    while (installers.isDefaultFolder || installers.busy != nil) && ContinuousClock.now < folderDeadline {
        try await Task.sleep(for: .milliseconds(50))
    }
    try #require(installers.folderName == "Studio Library" && installers.visibleItems.map(\.name) == ["Custom.pkg"])
    try await Task.sleep(for: .milliseconds(200))
    try press(suffix: "恢复默认")
    try await Task.sleep(for: .milliseconds(350))
    #expect(installers.isDefaultFolder && installers.snapshot?.downloads.contains { $0.name == file.lastPathComponent } == true)

    let imageContents = root.appendingPathComponent("Image Contents")
    try fm.createDirectory(at: imageContents, withIntermediateDirectories: true)
    try Data("temporary image fixture".utf8).write(to: imageContents.appendingPathComponent("Readme.txt"))
    let images = (0..<12).map { downloads.appendingPathComponent("A Scan Fixture \($0).dmg") }
    let firstImage = try #require(images.first)
    let imageCreated = try await Task.detached {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = ["create", "-quiet", "-format", "UDZO", "-fs", "HFS+", "-volname", "ShelfStop-" + UUID().uuidString.prefix(10),
                             "-srcfolder", imageContents.path, firstImage.path]
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }.value
    try #require(imageCreated)
    for image in images.dropFirst() { try fm.copyItem(at: firstImage, to: image) }
    try #require(await installers.readSnapshot())
    installers.chooseCategory(.audioPlugins)
    let backgroundScan = try #require(installers.activeRecognition)
    defer { if installers.activeRecognition === backgroundScan { installers.stopPluginRecognition() } }
    try await Task.sleep(for: .milliseconds(250))
    try press(suffix: "整理记录")
    try await Task.sleep(for: .milliseconds(250))
    try #require(installers.page == .history && installers.activeRecognition === backgroundScan)
    let historyLabels = try textCandidates(in: host).map(\.string).joined().filter { !$0.isWhitespace }
    let hasStop = historyLabels.contains("停止识别")
    #expect(hasStop, "\(historyLabels)")
    if hasStop { try press(suffix: "停止识别") }
    else { installers.stopPluginRecognition() }
    let stopDeadline = ContinuousClock.now + .seconds(12)
    while installers.activeRecognition != nil && ContinuousClock.now < stopDeadline {
        try await Task.sleep(for: .milliseconds(30))
    }
    try #require(installers.busy == nil && backgroundScan.phase == .stopped)
    #expect(installers.page == .history)
    for image in images { try fm.removeItem(at: image) }

    sidebar.selectRowIndexes(IndexSet(integer: libraryRow), byExtendingSelection: false)
    try await Task.sleep(for: .milliseconds(250))
    #expect(plugins.page == .library && host.window === window)

    plugins.receipts = [
        Receipt(id: "test.fixture.edition", version: "1", date: nil, base: "/", plugins: ["/fixture/Écho Room.vst3"]),
        Receipt(id: "test.fixture.secondary", version: "2", date: nil, base: "/", plugins: ["/fixture/Other Keys.clap"]),
        Receipt(id: "test.fixture.ignored", version: "1", date: nil, base: "/", plugins: ["/fixture/Echo Room.component"]),
    ]
    plugins.ignored.insert("test.fixture.ignored")
    let selectedReceipt = try #require(plugins.receipts.first)
    plugins.selectedPackage = selectedReceipt.id
    plugins.packageSelection = Set(selectedReceipt.plugins)
    sidebar.selectRowIndexes(IndexSet(integer: libraryRow + 1), byExtendingSelection: false)
    try await Task.sleep(for: .milliseconds(350))
    try #require(plugins.page == .receipts)
    func visibleReceiptCount() -> Int {
        views(host).compactMap { $0 as? NSTableView }.filter { $0 !== sidebar }
            .reduce(0) { $0 + $1.numberOfRows }
    }
    #expect(visibleReceiptCount() == 2)
    func searchReceipts(_ text: String) async throws -> Int {
        let field = try #require(views(host).compactMap { $0 as? NSTextField }.first { $0.isEditable })
        try #require(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        try await Task.sleep(for: .milliseconds(250))
        return visibleReceiptCount()
    }
    #expect(try await searchReceipts("  eChO RoOm  ") == 1)
    #expect(plugins.selectedPackage == selectedReceipt.id && plugins.packageSelection == Set(selectedReceipt.plugins))
    plugins.protect(["/fixture"], add: true)
    try await Task.sleep(for: .milliseconds(250))
    let protectedReceiptText = try textCandidates(in: host).map(\.string).joined().filter { !$0.isWhitespace }
    #expect(plugins.packageSelection.isEmpty && protectedReceiptText.contains("预览0项"), "\(protectedReceiptText)")
    plugins.protect(["/fixture"], add: false)
    #expect(plugins.packageSelection.isEmpty)
    plugins.packageSelection = Set(selectedReceipt.plugins)
    #expect(try await searchReceipts("unmatched fixture") == 0)
    #expect(plugins.selectedPackage == nil && plugins.packageSelection.isEmpty)
    let receiptText = try textCandidates(in: host).map(\.string).joined().filter { !$0.isWhitespace }
    #expect(receiptText.contains("选择一张安装收据"))
    #expect(try await searchReceipts("SECONDARY") == 1)
    #expect(try await searchReceipts("eChO RoOm") == 1)
    #expect(plugins.selectedPackage == nil && plugins.packageSelection.isEmpty)

    func recoveryText() throws -> String {
        try textCandidates(in: host).map(\.string).joined().filter { !$0.isWhitespace }
    }
    func waitForRecoveryView(allowingMessage: Bool = false) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while plugins.busy != nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        try #require(plugins.busy == nil && (allowingMessage || plugins.message == nil))
        try await Task.sleep(for: .milliseconds(250))
    }
    plugins.page = .vault
    try await waitForRecoveryView()
    #expect(try recoveryText().contains("恢复区是空的"))

    let damagedBatch = layout.store.appendingPathComponent("Batches").appendingPathComponent(UUID().uuidString)
    let manifest = damagedBatch.appendingPathComponent("manifest.json")
    let damagedBytes = Data("{".utf8)
    try fm.createDirectory(at: damagedBatch, withIntermediateDirectories: true)
    try damagedBytes.write(to: manifest)
    plugins.refresh()
    try await waitForRecoveryView()
    #expect(plugins.history.isEmpty && plugins.historyWarnings.count == 1)
    let unreadable = try recoveryText()
    #expect(unreadable.contains("恢复记录无法读取") && !unreadable.contains("恢复区是空的"), "\(unreadable)")
    try press(suffix: "条扫描提示")
    try await Task.sleep(for: .milliseconds(250))
    let recoverySheet = try #require(window.attachedSheet)
    let sheetHost = try #require(recoverySheet.contentView)
    let warningDetails = try textCandidates(in: sheetHost).map(\.string).joined().filter { !$0.isWhitespace }
    #expect(warningDetails.contains("无法读取批次"))
    try press(suffix: "完成", in: recoverySheet)
    try await Task.sleep(for: .milliseconds(250))

    let recoveryRoot = layout.root(.vst3, user: true)
    let originalFolder = recoveryRoot.appendingPathComponent("Recover Vendor")
    let recoverablePlugin = originalFolder.appendingPathComponent("Recover Fixture.vst3")
    let secondPlugin = recoveryRoot.appendingPathComponent("Second Fixture.vst3")
    let fixtureBytes = Data("recovery fixture".utf8)
    let payload = recoverablePlugin.appendingPathComponent("fixture")
    let secondPayload = secondPlugin.appendingPathComponent("fixture")
    for file in [payload, secondPayload] {
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fixtureBytes.write(to: file)
    }
    let recoveryBatch = try Vault(layout).stage([Candidate(recoverablePlugin.path), Candidate(secondPlugin.path)])
    let replacementBytes = Data("reinstalled fixture".utf8)
    try fm.createDirectory(at: recoverablePlugin, withIntermediateDirectories: true)
    try replacementBytes.write(to: payload)
    plugins.refresh()
    try await waitForRecoveryView()
    #expect(plugins.history.map(\.id) == [recoveryBatch.id] && plugins.historyWarnings.count == 1)
    let partial = try recoveryText()
    #expect(partial.contains("个操作批次无法读取") && partial.contains("RecoverFixture.vst3"), "\(partial)")

    func restoreEntry(at row: Int) async throws {
        let table = try #require(views(host).compactMap { $0 as? NSTableView }.first { $0 !== sidebar && $0.numberOfRows == 2 })
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        try await Task.sleep(for: .milliseconds(150))
        try press(suffix: "恢复原位")
        try await waitForRecoveryView(allowingMessage: true)
    }
    try await restoreEntry(at: 0)
    #expect(plugins.message?.contains("原位置已有同名项目") == true)
    #expect(try Data(contentsOf: payload) == replacementBytes)
    plugins.message = nil
    try await Task.sleep(for: .milliseconds(250))

    try await restoreEntry(at: 1)
    #expect(plugins.message == nil)
    #expect(try Data(contentsOf: secondPayload) == fixtureBytes)
    #expect(plugins.history.first?.entries.first?.state == .stored)
    #expect(plugins.history.first?.entries.first?.note.contains("原位置已有同名项目") == true)
    plugins.message = nil
    try await Task.sleep(for: .milliseconds(250))

    let movedAside = fixture.appendingPathComponent("Reinstalled.vst3")
    try fm.moveItem(at: recoverablePlugin, to: movedAside)
    let parkedFolder = fixture.appendingPathComponent("Parked Vendor Folder")
    try fm.moveItem(at: originalFolder, to: parkedFolder)
    try press(suffix: "全选可恢复项")
    try await Task.sleep(for: .milliseconds(150))
    try press(suffix: "恢复原位")
    try await waitForRecoveryView(allowingMessage: true)
    #expect(plugins.message?.contains("原位置的文件夹不可用") == true)
    #expect(plugins.message?.contains(originalFolder.path) == true)
    #expect(plugins.history.first?.entries.first?.state == .stored)
    plugins.message = nil
    try await Task.sleep(for: .milliseconds(250))
    try fm.moveItem(at: parkedFolder, to: originalFolder)
    try await restoreEntry(at: 0)
    try #require(plugins.message == nil)
    #expect(try Data(contentsOf: payload) == fixtureBytes)
    #expect(try Data(contentsOf: movedAside.appendingPathComponent("fixture")) == replacementBytes)
    #expect(plugins.history.first?.entries.first?.state == .restored)
    #expect(plugins.history.first?.entries.first?.note.isEmpty == true)
    #expect(try Data(contentsOf: manifest) == damagedBytes)

    try fm.removeItem(at: damagedBatch)
    plugins.refresh()
    try await waitForRecoveryView()
    #expect(plugins.historyWarnings.isEmpty)
    #expect(try !recoveryText().contains("无法读取"))

    plugins.page = .library
    plugins.selected = [recoverablePlugin.path, secondPlugin.path]
    let parkedPlugin = fixture.appendingPathComponent("Moved Second.vst3")
    try fm.moveItem(at: secondPlugin, to: parkedPlugin)
    try await Task.sleep(for: .milliseconds(250))
    try press(suffix: "预览停用")
    try await waitForRecoveryView()
    let deactivation = try #require(plugins.plan)
    #expect(deactivation.items.map(\.path) == [recoverablePlugin.path])
    #expect(deactivation.preview.retained == [secondPlugin.path + " · 找不到插件，请刷新插件库"])
    let previewWindow = try #require(window.attachedSheet)
    let previewHost = try #require(previewWindow.contentView)
    let previewLabels = try textCandidates(in: previewHost).map(\.string).joined().filter { !$0.isWhitespace }
    #expect(previewLabels.contains("停用预览") && previewLabels.contains("将跳过"), "\(previewLabels)")
    try press(suffix: "取消", in: previewWindow)
    try await Task.sleep(for: .milliseconds(250))
    #expect(window.attachedSheet == nil && plugins.plan == nil)
    #expect(try Data(contentsOf: payload) == fixtureBytes)
    #expect(try Data(contentsOf: parkedPlugin.appendingPathComponent("fixture")) == fixtureBytes)

    try fm.moveItem(at: parkedPlugin, to: secondPlugin)
    plugins.refresh()
    try await waitForRecoveryView()
    sidebar.selectRowIndexes(IndexSet(integer: sidebar.numberOfRows - 1), byExtendingSelection: false)
    try await Task.sleep(for: .milliseconds(250))
    try #require(plugins.page == .snapshots)
    try press(suffix: "记录当前清单")
    try await Task.sleep(for: .milliseconds(250))
    let baseline = try #require(plugins.baseline)
    try #require(baseline.plugins.count == 2)
    let unchanged = try textCandidates(in: host).map(\.string).joined().filter { !$0.isWhitespace }
    #expect(unchanged.contains("相对基准没有变化"))

    let previousDate = try #require(baseline.plugins.first { $0.path == recoverablePlugin.path }).modified
    try fm.setAttributes([.modificationDate: previousDate.addingTimeInterval(60)], ofItemAtPath: recoverablePlugin.path)
    try fm.moveItem(at: secondPlugin, to: parkedPlugin)
    for name in ["New One.vst3", "New Two.vst3"] {
        try fm.createDirectory(at: recoveryRoot.appendingPathComponent(name), withIntermediateDirectories: false)
    }
    plugins.refresh()
    try await waitForRecoveryView()
    try #require(plugins.differences.count == 4)
    let comparison = try textCandidates(in: host).map(\.string).joined().filter { !$0.isWhitespace }
    #expect(comparison.contains("新增2") && comparison.contains("移除1") && comparison.contains("变更1"), "对比页窗口文字 \(comparison)")
}

@MainActor
private func textCandidates(in host: NSView) throws -> [VNRecognizedText] {
    host.layoutSubtreeIfNeeded()
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    let image = try #require(bitmap.cgImage)
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "en-US"]
    request.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: image).perform([request])
    return (request.results ?? []).compactMap { $0.topCandidates(1).first }
}

// Dispatch the native click only to this test window.
@MainActor
func pressFixtureButton(_ suffix: String, in clickWindow: NSWindow) throws {
    let host = try #require(clickWindow.contentView)
    let labels = try textCandidates(in: host)
    func normalized(_ label: String) -> String {
        label.filter { !$0.isWhitespace && !".…⋯•·".contains($0) }
    }
    let wanted = normalized(suffix)
    let label = try #require(labels.first { normalized($0.string) == wanted } ??
                             labels.first { normalized($0.string).hasSuffix(wanted) },
                             "按钮文字 \(suffix)，当前窗口文字 \(labels.map(\.string))")
    let range = label.string.range(of: suffix, options: .backwards) ?? label.string.startIndex..<label.string.endIndex
    let box = try #require(try label.boundingBox(for: range)).boundingBox
    let point = host.convert(CGPoint(x: host.bounds.width * box.midX,
        y: host.bounds.height * (host.isFlipped ? 1 - box.midY : box.midY)), to: nil)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: clickWindow.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
        clickWindow.sendEvent(event)
    }
}
