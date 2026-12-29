import AppKit
import InstallerShelfCore
import InstallerShelfWorkflow
import ScreenCaptureKit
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
    let plugins = Model(defaults: defaults)
    for (name, format) in [("Button 2", Format.clap), ("Button 10", .vst3)] {
        plugins.inventory.plugins.append(Plugin(path: "/" + name, name: name, format: format, scope: "当前用户",
                                                version: "1.0", bundleID: name, modified: Date(), link: false))
    }
    plugins.selected = ["/Button 2"]
    plugins.inventoryReady = true
    plugins.receiptReady = true
    let host = NSHostingView(rootView: MainView().environment(plugins).environmentObject(installers)
        .defaultAppStorage(defaults).environment(\.locale, Locale(identifier: "zh_CN")))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1190, height: 740),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(350))
    #expect(installers.snapshot == nil)
    func views(_ view: NSView) -> [NSView] {
        guard !view.isHidden else { return [] }
        return [view] + view.subviews.flatMap(views)
    }
    func verifyInspectorLayout(in table: NSTableView, key: String) async throws {
        let viewport = try #require(table.enclosingScrollView)
        let widthWithInspector = viewport.bounds.width
        let initialNameWidth = table.tableColumns.first { $0.title == "插件" }?.width
        defaults.set(false, forKey: key)
        try await Task.sleep(for: .milliseconds(320))
        #expect(viewport.bounds.width > widthWithInspector + 150)
        if let initialNameWidth {
            let expanded = try #require(table.tableColumns.first { $0.title == "插件" })
            #expect(expanded.width > initialNameWidth + 40)
            let edge = table.rect(ofColumn: table.numberOfColumns - 1).maxX
            #expect(abs(viewport.contentSize.width - edge) < 28)
        }
        defaults.set(true, forKey: key)
        try await Task.sleep(for: .milliseconds(45))
        defaults.set(false, forKey: key)
        try await Task.sleep(for: .milliseconds(45))
        defaults.set(true, forKey: key)
        try await Task.sleep(for: .milliseconds(330))
        #expect(abs(viewport.bounds.width - widthWithInspector) <= 1)
    }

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
    let dateColumn = try #require(catalogTable.tableColumns.first { $0.title == "日期" })
    let manualWidth = dateColumn.width + 10
    dateColumn.width = manualWidth
    _ = try await clickHeader("插件")
    #expect(abs(dateColumn.width - manualWidth) < 1)
    #expect(plugins.catalogSort.order == .forward && plugins.visibleCatalog.first?.plugin.name == "Button 2")
    _ = try await clickHeader("格式")
    #expect(plugins.catalogOrder == .format && plugins.selected == ["/Button 2"])
    #expect(!catalogTable.sortDescriptors.isEmpty)
    window.setContentSize(NSSize(width: 890, height: 560))
    try await Task.sleep(for: .milliseconds(220))
    #expect(catalogTable.tableColumns.filter { !$0.isHidden }.map(\.title) == ["插件", "厂商", "类型", "格式"])
    let formats: NSView
    if let tabs = fixtureSegments(in: host, matching: { $0.segmentCount > 0 && $0.label(forSegment: 0) == "全部格式" }) {
        formats = tabs
    } else {
        formats = try #require(views(host).compactMap { $0 as? ShelfChoiceTrack.Track }.first)
    }
    let originalSize = formats.frame.size
    plugins.format = .clap
    try await Task.sleep(for: .milliseconds(220))
    #expect(plugins.visibleCatalog.count == 1 && !formats.isHiddenOrHasHiddenAncestor)
    #expect(formats.window === window && formats.frame.size == originalSize)
    plugins.format = nil
    plugins.catalogOrder = .newest
    try await Task.sleep(for: .milliseconds(120))
    #expect(plugins.catalogOrder == .newest && plugins.selected == ["/Button 2"])
    window.setContentSize(NSSize(width: 1190, height: 740))
    try await Task.sleep(for: .milliseconds(220))
    #expect(catalogTable.tableColumns.allSatisfy { !$0.isHidden } && plugins.catalogOrder == .newest)
    plugins.catalogOrder = .format
    try await Task.sleep(for: .milliseconds(120))
    try await verifyInspectorLayout(in: catalogTable, key: "shelfInspector")
    #expect(plugins.selected == ["/Button 2"])
    let firstCell = catalogTable.rect(ofRow: 0)
    let point = catalogTable.convert(NSPoint(x: firstCell.minX + 20, y: firstCell.midY), to: nil)
    let rightClick = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
                                                     timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                     eventNumber: 0, clickCount: 1, pressure: 1))
    let contextMenu = try #require(catalogTable.menu(for: rightClick))
    let favorite = try #require(contextMenu.item(withTitle: "加入收藏"))
    let action = try #require(favorite.action)
    #expect(NSApp.sendAction(action, to: favorite.target, from: favorite))
    #expect(plugins.favorites == ["/Button 2"])
    catalogTable.selectRowIndexes(IndexSet(integersIn: 0..<2), byExtendingSelection: false)
    #expect(plugins.selected == ["/Button 2", "/Button 10"])
    // The window returns to this size. Use the actual selected row instead of OCR on the inactive label.
    let sidebar = try #require(views(host).compactMap { $0 as? SidebarHighlightView }.first)
    let libraryPoint = sidebar.convert(sidebar.selectionLayer.position, to: nil)
    try await pressFixtureButton("安装包", in: window, leading: 174)
    try await Task.sleep(for: .milliseconds(450))
    #expect(plugins.page == .installers)
    #expect(catalogTable.isHiddenOrHasHiddenAncestor)
    let extra = try #require(installers.snapshot?.downloads.first { $0.name == larger.lastPathComponent })
    installers.setChecked(false, for: extra)
    installers.selectedItemID = file.lastPathComponent
    let installerTable = try await clickHeader("大小")
    #expect(installerTable.rect(ofRow: 0).height >= 44)
    if installerTable.rowHeight >= 44 { #expect(!installerTable.usesAutomaticRowHeights) }
    let firstDirection = installers.fileSort.order
    let firstNames = installers.visibleItems.map(\.name)
    _ = try await clickHeader("大小")
    #expect(installers.order == .largest && installers.fileSort.order != firstDirection)
    #expect(installers.visibleItems.map(\.name) == Array(firstNames.reversed()))
    try await verifyInspectorLayout(in: installerTable, key: "showInstallerInspector")
    #expect(installers.selectedItemID == file.lastPathComponent && installers.checkedItems.map(\.name) == [file.lastPathComponent])
    func press(suffix: String, in target: NSWindow? = nil) async throws {
        try await pressFixtureButton(suffix, in: target ?? window)
    }
    // Introduce a named installer and a neutral plug-in bundle after the initial page scan.
    let named = downloads.appendingPathComponent("FabFilter Pro-Q 4.pkg")
    try Data("opaque".utf8).write(to: named)
    let bundle = downloads.appendingPathComponent("Keys.clap/Contents/MacOS")
    try fm.createDirectory(at: bundle, withIntermediateDirectories: true)
    try Data("fixture".utf8).write(to: bundle.appendingPathComponent("Keys"))
    try await press(suffix: "键识别插件安装包")
    let end = ContinuousClock.now + .seconds(20)
    while (window.attachedSheet == nil || installers.busy != nil) && ContinuousClock.now < end {
        try await Task.sleep(for: .milliseconds(30))
    }
    let sheet = try #require(window.attachedSheet)
    let report = try #require(installers.recognitionReport)
    #expect(report.phase == .complete && report.groups[.confirmed]?.first?.item.name == "Keys.clap")
    #expect(report.groups[.possible]?.first?.item.name == named.lastPathComponent)
    try await Task.sleep(for: .milliseconds(300))
    try await press(suffix: "全选已确认", in: sheet)
    #expect(installers.selectedPlugins(in: report).map(\.name) == ["Keys.clap"])
    try await Task.sleep(for: .milliseconds(200))
    let recognitionRoot = try #require(sheet.contentView)
    let recognitionRows = try #require(views(recognitionRoot).compactMap { $0 as? NSTableView }.first { $0.numberOfRows == 1 })
    let dark = sheet.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    let fill = NSColor(ShelfColors(dark: dark, contrast: false, showBorders: false).rowSelection)
    let checked = try await NativeRowBitmap(window: sheet)
    if let directory = ProcessInfo.processInfo.environment["PLUGIN_SHELF_PREVIEW_DIRECTORY"] {
        let file = URL(fileURLWithPath: directory).appendingPathComponent("recognition-checked.png")
        try checked.bitmap.representation(using: .png, properties: [:])?.write(to: file)
    }
    #expect(checked.hasRowFill(fill, at: 0, in: recognitionRows))
    try await press(suffix: "取消全选已确认", in: sheet)
    #expect(installers.selectedPlugins(in: report).isEmpty)
    try await Task.sleep(for: .milliseconds(200))
    let cleared = try await NativeRowBitmap(window: sheet)
    #expect(!cleared.hasRowFill(fill, at: 0, in: recognitionRows))
    try await press(suffix: "疑似 1", in: sheet)
    let closeInset = ShelfMetrics.margin + ShelfMetrics.compactHeight / 2
    let closeCenter = NSPoint(x: recognitionRoot.bounds.maxX - closeInset,
                              y: recognitionRoot.isFlipped ? recognitionRoot.bounds.minY + closeInset
                                  : recognitionRoot.bounds.maxY - closeInset)
    try pressFixtureButton(at: recognitionRoot.convert(closeCenter, to: nil), in: sheet)
    try await Task.sleep(for: .milliseconds(350))
    #expect(window.attachedSheet == nil && installers.recognitionReport == nil)
    let newItem = try #require(installers.snapshot?.downloads.first { $0.name == named.lastPathComponent })
    installers.setChecked(false, for: newItem)
    installers.setChecked(true, for: extra)
    window.setContentSize(NSSize(width: 890, height: 620))
    try await Task.sleep(for: .milliseconds(300))
    try await press(suffix: "移到废纸篓")
    try await Task.sleep(for: .milliseconds(300))
    let trashSheet = try #require(window.attachedSheet)
    let trash = try #require(installers.trashRequest)
    #expect(trash.source == .downloads)
    #expect(Set(trash.items.map(\.name)) == [file.lastPathComponent, larger.lastPathComponent])
    let trashText = try await fixtureWindowLabels(trashSheet).map(\.string).joined().filter { !$0.isWhitespace }
    #expect(trashText.contains("将2项移到废纸篓") && trashText.contains("下载"))
    #expect(fm.fileExists(atPath: file.path) && fm.fileExists(atPath: larger.path))
    try await press(suffix: "取消", in: trashSheet)
    try await Task.sleep(for: .milliseconds(350))
    #expect(window.attachedSheet == nil && installers.trashRequest == nil)
    #expect(fm.fileExists(atPath: file.path) && fm.fileExists(atPath: larger.path))
    #expect(installers.snapshot?.history.isEmpty == true)
    installers.setChecked(false, for: extra)
    try await Task.sleep(for: .milliseconds(150))
    func fileViewportHeight() throws -> CGFloat {
        let table = try #require(views(host).compactMap { $0 as? NSTableView }.first {
            $0.tableColumns.contains { $0.title == "名称" }
        })
        return try #require(table.enclosingScrollView).bounds.height
    }
    #expect(installers.notice == nil)
    let availableHeight = try fileViewportHeight()
    try await press(suffix: "归档 1 项")
    try await Task.sleep(for: .milliseconds(400))
    #expect(!fm.fileExists(atPath: file.path))
    #expect(installers.notice?.batchID != nil)
    #expect(try abs(fileViewportHeight() - availableHeight) <= 1)
    window.setContentSize(NSSize(width: 1190, height: 740))
    try await Task.sleep(for: .milliseconds(300))
    try await press(suffix: "已归档")
    try await Task.sleep(for: .milliseconds(250))
    _ = try await clickHeader("格式")
    #expect(installers.page == .archive && installers.order == .format)
    try await press(suffix: "移到废纸篓")
    try await Task.sleep(for: .milliseconds(300))
    let archiveTrashSheet = try #require(window.attachedSheet)
    let archiveTrash = try #require(installers.trashRequest)
    #expect(archiveTrash.source == .archive && archiveTrash.items.map(\.name) == [file.lastPathComponent])
    try await press(suffix: "取消", in: archiveTrashSheet)
    try await Task.sleep(for: .milliseconds(350))
    #expect(window.attachedSheet == nil && installers.trashRequest == nil)
    #expect(fm.fileExists(atPath: installers.locations.archive.appendingPathComponent(file.lastPathComponent).path))
    try await press(suffix: "整理记录")
    try await Task.sleep(for: .milliseconds(300))
    #expect(installers.page == .history && plugins.page == .installers)
    let historyTable = try await clickHeader("项目数量")
    let direction = try #require(historyTable.sortDescriptors.first).ascending
    _ = try await clickHeader("项目数量")
    #expect(historyTable.sortDescriptors.first?.ascending != direction)
    // Target the trailing action in the bottom bar. OCR can merge the notice's separate undo button.
    let bottomInset = ShelfMetrics.gap + 6 + ShelfMetrics.actionHeight / 2
    let batchAction = NSPoint(x: host.bounds.maxX - ShelfMetrics.margin - 60,
                              y: host.isFlipped ? host.bounds.maxY - bottomInset : host.bounds.minY + bottomInset)
    try pressFixtureButton(at: host.convert(batchAction, to: nil), in: window)
    try await Task.sleep(for: .milliseconds(350))
    #expect(try Data(contentsOf: file) == Data("fixture".utf8))
    let historyScroll = try #require(historyTable.enclosingScrollView)
    let heightWithNotice = historyScroll.bounds.height
    #expect(installers.notice != nil)
    installers.dismissNotice()
    try await Task.sleep(for: .milliseconds(180))
    #expect(abs(historyScroll.bounds.height - heightWithNotice) <= 1)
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
    try await press(suffix: "选择文件夹")
    try #require(visited && installers.isDefaultFolder && installers.page == .history)
    installers.chooseFolder(custom)
    let folderDeadline = ContinuousClock.now + .seconds(8)
    while (installers.isDefaultFolder || installers.busy != nil) && ContinuousClock.now < folderDeadline {
        try await Task.sleep(for: .milliseconds(50))
    }
    try #require(installers.folderName == "Studio Library" && installers.visibleItems.map(\.name) == ["Custom.pkg"])
    try await Task.sleep(for: .milliseconds(200))
    try await press(suffix: "恢复默认")
    try await Task.sleep(for: .milliseconds(350))
    #expect(installers.isDefaultFolder && installers.snapshot?.downloads.contains { $0.name == file.lastPathComponent } == true)
    try pressFixtureButton(at: libraryPoint, in: window)
    try await Task.sleep(for: .milliseconds(250))
    #expect(plugins.page == .library && host.window === window)
    let returnedTable = try #require(views(host).compactMap { $0 as? NSTableView }.first {
        !$0.isHiddenOrHasHiddenAncestor && $0.numberOfRows == plugins.visibleCatalog.count
    })
    #expect(returnedTable.window === window)
    #expect(returnedTable.sortDescriptors == catalogTable.sortDescriptors)
    #expect(returnedTable.selectedRowIndexes == IndexSet(integersIn: 0..<2))
    #expect(plugins.selected == ["/Button 2", "/Button 10"])
    plugins.page = .vault
    try await Task.sleep(for: .milliseconds(80))
    plugins.focusLibrarySearch()
    try await Task.sleep(for: .milliseconds(230))
    #expect(plugins.page == .library && window.firstResponder is NSTextView)
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func installerExclusionButtonFiltersConfirmedPackagesBesideRecognitionResults() async throws {
    _ = NSApplication.shared
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let downloads = root.appendingPathComponent("Downloads")
    let confirmed = downloads.appendingPathComponent("Slate Setup.pkg")
    let possible = downloads.appendingPathComponent("FabFilter Pro-Q 4.pkg")
    let unknown = downloads.appendingPathComponent("Field Notes.pkg")
    let payload = confirmed.appendingPathComponent("Contents/Resources/Copper Delay.clap/Contents/MacOS")
    try fm.createDirectory(at: payload, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let executable = payload.appendingPathComponent("Delay")
    try Data("fixture".utf8).write(to: executable)
    try Data("opaque".utf8).write(to: possible)
    try Data("opaque".utf8).write(to: unknown)
    let installers = ShelfModel(store: ShelfStore(locations: ShelfLocations(downloads: downloads,
        stateDirectory: root.appendingPathComponent("State"))))
    let suite = "test.PluginShelf.nativeInstallerExclusion." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let layout = RackCore.Layout(user: root.appendingPathComponent("UserLibrary"),
                                 system: root.appendingPathComponent("SystemLibrary"),
                                 applications: root.appendingPathComponent("Applications"),
                                 store: root.appendingPathComponent("CatalogState"))
    let plugins = Model(layout: layout, defaults: defaults)
    plugins.inventoryReady = true
    plugins.receiptReady = true
    plugins.page = .installers
    let host = NSHostingView(rootView: MainView().environment(plugins).environmentObject(installers)
        .defaultAppStorage(defaults).environment(\.locale, Locale(identifier: "zh_CN")))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 890, height: 620),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(350))

    func verifyButtonOrder(nextTo recognitionTitle: String) async throws {
        let labels = try await fixtureWindowLabels(window)
        func bounds(of title: String) throws -> CGRect {
            let label = try #require(labels.first { $0.string.contains(title) },
                                     "按钮文字 \(title)，当前窗口文字 \(labels.map(\.string))")
            let range = try #require(label.string.range(of: title))
            return try #require(try label.boundingBox(for: range)).boundingBox
        }
        let excludeBounds = try bounds(of: "排除音频插件")
        let recognitionBounds = try bounds(of: recognitionTitle)
        #expect(excludeBounds.maxX < recognitionBounds.minX)
        #expect(abs(excludeBounds.midY - recognitionBounds.midY) * host.bounds.height < 10)
    }
    let retained: Set = [possible.lastPathComponent, unknown.lastPathComponent]
    let fullList = retained.union([confirmed.lastPathComponent])
    #expect(abs(host.bounds.width - 890) <= 1)
    try #require(Set(installers.visibleItems.map(\.name)) == fullList)
    try await verifyButtonOrder(nextTo: "键识别插件安装包")
    try await pressFixtureButton("键识别插件安装包", in: window)
    let deadline = ContinuousClock.now + .seconds(10)
    while (window.attachedSheet == nil || installers.busy != nil) && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(30))
    }
    let report = try #require(installers.recognitionReport)
    try #require(report.phase == .complete)
    try #require(report.groups[.confirmed]?.map(\.item.name) == [confirmed.lastPathComponent])
    try #require(report.groups[.possible]?.map(\.item.name) == [possible.lastPathComponent])
    try #require(report.groups[.unknown]?.map(\.item.name) == [unknown.lastPathComponent])
    installers.dismissPluginRecognition(report)
    try await Task.sleep(for: .milliseconds(350))
    try #require(window.attachedSheet == nil)
    try await verifyButtonOrder(nextTo: "查看识别结果")

    try await pressFixtureButton("排除音频插件", in: window)
    #expect(installers.excludesAudioPlugins)
    #expect(Set(installers.visibleItems.map(\.name)) == retained)
    #expect(fm.fileExists(atPath: executable.path))
    try await Task.sleep(for: .milliseconds(200))
    try await pressFixtureButton("排除音频插件", in: window)
    #expect(!installers.excludesAudioPlugins)
    #expect(Set(installers.visibleItems.map(\.name)) == fullList)
}

// Dispatch the native click only to this test window.
@MainActor
func pressFixtureButton(_ suffix: String, in clickWindow: NSWindow, leading: CGFloat? = nil) async throws {
    let point = try await fixtureButtonPoint(suffix, in: clickWindow, leading: leading)
    try pressFixtureButton(at: point, in: clickWindow)
}

@MainActor
func fixtureButtonPoint(_ suffix: String, in clickWindow: NSWindow, leading: CGFloat? = nil) async throws -> NSPoint {
    let host = try #require(clickWindow.contentView)
    let labels = try await fixtureWindowLabels(clickWindow, leading: leading)
    func normalized(_ label: String) -> String {
        label.filter { !$0.isWhitespace && !".…⋯•·".contains($0) }
    }
    let wanted = normalized(suffix)
    let label = try #require(labels.first { normalized($0.string) == wanted } ??
                             labels.first { normalized($0.string).hasSuffix(wanted) },
                             "按钮文字 \(suffix)，当前窗口文字 \(labels.map(\.string))")
    let box = try #require(try label.boundingBox(for: label.string.startIndex..<label.string.endIndex)).boundingBox
    return host.convert(CGPoint(x: host.bounds.width * box.midX,
        y: host.bounds.height * (host.isFlipped ? 1 - box.midY : box.midY)), to: nil)
}

@MainActor
private func pressFixtureButton(at point: NSPoint, in clickWindow: NSWindow) throws {
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: clickWindow.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
        clickWindow.sendEvent(event)
    }
}

@MainActor
func fixtureSegments(in view: NSView, matching predicate: (NSSegmentedControl) -> Bool) -> NSSegmentedControl? {
    guard !view.isHidden else { return nil }
    if let control = view as? NSSegmentedControl, predicate(control) { return control }
    for child in view.subviews {
        if let match = fixtureSegments(in: child, matching: predicate) { return match }
    }
    return nil
}

@MainActor
func trackFixtureSegment(_ control: NSSegmentedControl, from start: NSPoint, through steps: [NSPoint] = [],
                         to end: NSPoint) throws {
    let window = try #require(control.window)
    func event(_ type: NSEvent.EventType, _ point: NSPoint) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: control.convert(point, to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
    }
    // Queueing via NSApp.postEvent can stop the Swift Testing runner's main run loop.
    window.sendEvent(try event(.leftMouseDown, start))
    for point in steps { window.sendEvent(try event(.leftMouseDragged, point)) }
    window.sendEvent(try event(.leftMouseUp, end))
}

@MainActor
func fixtureWindowImage(_ window: NSWindow) async throws -> CGImage {
    let host = try #require(window.contentView)
    host.layoutSubtreeIfNeeded()
    // cacheDisplay can omit entire composited panes. Capture only this process's test window.
    window.displayIfNeeded()
    let content = try await SCShareableContent.currentProcess
    let target = try #require(content.windows.first { $0.windowID == CGWindowID(window.windowNumber) })
    let filter = SCContentFilter(desktopIndependentWindow: target)
    let scale = CGFloat(filter.pointPixelScale)
    let config = SCStreamConfiguration()
    config.width = Int((filter.contentRect.width * scale).rounded())
    config.height = Int((filter.contentRect.height * scale).rounded())
    config.ignoreShadowsSingleWindow = true
    config.showsCursor = false
    config.includeChildWindows = false
    let frame = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    let rect = host.convert(host.bounds, to: nil)
    let crop = CGRect(x: rect.minX * scale, y: CGFloat(frame.height) - rect.maxY * scale,
                      width: rect.width * scale, height: rect.height * scale)
    return try #require(frame.cropping(to: crop))
}

@MainActor
private func fixtureWindowLabels(_ window: NSWindow, leading: CGFloat? = nil) async throws -> [VNRecognizedText] {
    let host = try #require(window.contentView)
    let image = try await fixtureWindowImage(window)
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "en-US"]
    request.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: image).perform([request])
    return (request.results ?? []).filter { observation in
        if let leading { return observation.boundingBox.midX * host.bounds.width < leading }
        return true
    }.compactMap { $0.topCandidates(1).first }
}
