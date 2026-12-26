import AppKit
import SwiftUI
import Testing
@testable import PluginShelf

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func dropdownMenusRespondToKeyboardAndSwitchWithoutLeavingExtraPanels() async throws {
    let state = DropdownFixtureState()
    let window = try makeDropdownWindow(state: state)
    defer { window.close() }
    let host = try #require(window.contentView)
    let vendorPoint = DropdownFixture.vendorPoint(in: host)
    let kindPoint = DropdownFixture.kindPoint(in: host)

    try clickDropdownPoint(vendorPoint, in: window)
    let vendorPanel = try await waitForDropdown("显示厂商菜单") { dropdownPanel(in: window, rows: state.vendors.count) }
    let layer = try #require(vendorPanel.contentView?.layer)
    let arrival = try #require(layer.animation(forKey: "shelfDropdown"))
    #expect(arrival.duration > 0 && arrival.duration <= 0.25)
    #expect(!vendorPanel.isKeyWindow)

    try clickDropdownPoint(vendorPoint, in: window)
    let departure = try await waitForDropdown("同一触发器可启动关闭动画") {
        vendorPanel.ignoresMouseEvents ? layer.animation(forKey: "shelfDropdown") : nil
    }
    #expect(departure.duration < arrival.duration)
    try clickDropdownPoint(vendorPoint, in: window)
    let reversed = try await waitForDropdown("关闭期间再次点击复用同一面板") {
        dropdownPanel(in: window, rows: state.vendors.count).flatMap { $0.ignoresMouseEvents ? nil : $0 }
    }
    #expect(reversed === vendorPanel)
    try await Task.sleep(for: .seconds(departure.duration + 0.03))
    #expect(dropdownPanels(in: window).first === vendorPanel)

    try pressDropdownKey(125, "\u{f701}", in: window)
    try pressDropdownKey(36, "\r", in: window)
    _ = try await waitForDropdown("方向键和 Return 更新厂商条件") { state.vendor == 1 ? true : nil }
    _ = try await waitForDropdown("选择后关闭菜单") { dropdownPanels(in: window).isEmpty ? true : nil }

    try clickDropdownPoint(vendorPoint, in: window)
    _ = try await waitForDropdown("再次展开厂商菜单") { dropdownPanel(in: window, rows: state.vendors.count) }
    try clickDropdownPoint(kindPoint, in: window)
    let kindPanel = try await waitForDropdown("单次点击即可切换类型菜单") { dropdownPanel(in: window, rows: state.kindMenuRows) }
    #expect(dropdownPanels(in: window).count == 1)
    state.reduceMotion = true
    _ = try await waitForDropdown("减少动态效果开启后停止合成动画") {
        kindPanel.contentView?.layer?.animation(forKey: "shelfDropdown") == nil ? true : nil
    }

    let kindTable = try #require(kindPanel.contentView.flatMap(dropdownTable(in:)))
    try pressDropdownKey(119, "\u{f72b}", in: window)
    try pressDropdownKey(124, "\u{f703}", in: window)
    #expect(kindTable.numberOfRows == state.presets.count + 1)
    #expect(kindTable.selectedRow == 1)
    try pressDropdownKey(123, "\u{f702}", in: window)
    #expect(kindTable.numberOfRows == state.kindMenuRows)
    #expect(kindTable.selectedRow == state.kinds.count)

    try pressDropdownKey(53, "\u{1b}", in: window)
    _ = try await waitForDropdown("Escape 关闭菜单") { dropdownPanels(in: window).isEmpty ? true : nil }
    #expect(state.vendor == 1 && state.kind == 0 && state.preset == 0)

    try clickDropdownPoint(kindPoint, in: window)
    let reopened = try await waitForDropdown("重新展开类型菜单") { dropdownPanel(in: window, rows: state.kindMenuRows) }
    let table = try #require(reopened.contentView.flatMap(dropdownTable(in:)))
    let row = try await waitForDropdown("可见的效果器菜单项") {
        table.view(atColumn: 0, row: 1, makeIfNecessary: false)
    }
    #expect(row.accessibilityRole() == .menuItem && row.accessibilityLabel() == "效果器")
    try #require(row.accessibilityPerformPress())
    _ = try await waitForDropdown("辅助功能按下选项后更新类型并关闭菜单") {
        dropdownPanels(in: window).isEmpty && state.kind == 1 ? true : nil
    }

    try clickDropdownPoint(kindPoint, in: window)
    let outsidePanel = try await waitForDropdown("展开类型菜单验证外部点击") { dropdownPanel(in: window, rows: state.kindMenuRows) }
    let outsidePoint = DropdownFixture.outsidePoint(in: host)
    try #require(!outsidePanel.frame.contains(window.convertPoint(toScreen: outsidePoint)))
    try clickDropdownPoint(outsidePoint, in: window)
    _ = try await waitForDropdown("外部点击正常传递并关闭菜单") {
        dropdownPanels(in: window).isEmpty && state.outsidePresses == 1 ? true : nil
    }
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func dropdownLongListStaysOnScreenWithReducedMotion() async throws {
    let state = DropdownFixtureState(vendorCount: 80)
    state.reduceMotion = true
    let window = try makeDropdownWindow(state: state, dark: true)
    defer { window.close() }
    let host = try #require(window.contentView)
    let screen = try #require(window.screen)
    let point = DropdownFixture.vendorPoint(in: host)
    var openTimes: [Double] = []
    var openedPanels: Set<ObjectIdentifier> = []
    for _ in 0..<8 {
        let start = ContinuousClock.now
        try clickDropdownPoint(point, in: window)
        let panel = try await waitForDropdown("减少动态效果时可打开长菜单") { dropdownPanel(in: window, rows: state.vendors.count) }
        openedPanels.insert(ObjectIdentifier(panel))
        let elapsed = start.duration(to: .now).components
        openTimes.append(Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15)
        let table = try #require(panel.contentView.flatMap(dropdownTable(in:)))
        let scroll = try #require(table.enclosingScrollView)
        #expect(screen.visibleFrame.insetBy(dx: -1, dy: -1).contains(panel.frame))
        #expect(scroll.documentVisibleRect.height < table.bounds.height)
        #expect(panel.contentView?.layer?.animation(forKey: "shelfDropdown") == nil)
        if openTimes.count == 1, let directory = ProcessInfo.processInfo.environment["PLUGIN_SHELF_PREVIEW_DIRECTORY"] {
            let root = try #require(panel.contentView)
            let image = try NativeRowBitmap(root: root).bitmap
            let png = try #require(image.representation(using: .png, properties: [:]))
            let folder = URL(fileURLWithPath: directory, isDirectory: true)
            try png.write(to: folder.appendingPathComponent("dropdown-dark.png"))
        }

        try pressDropdownKey(53, "\u{1b}", in: window)
        _ = try await waitForDropdown("减少动态效果时可用 Escape 关闭") { dropdownPanels(in: window).isEmpty ? true : nil }
    }
    #expect(state.vendor == 0)
    _ = try await waitForDropdown("多次关闭后系统不再持有这些菜单面板") {
        NSApplication.shared.windows.contains(where: { openedPanels.contains(ObjectIdentifier($0)) }) ? nil : true
    }
    print("SHELF_DROPDOWN rows=\(state.vendors.count) reduce-motion=true dispatch-to-panel-ms \(openTimes)")
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func dropdownCheckedValueRemainsVisibleWhenKeyboardFocusMoves() async throws {
    for dark in [false, true] {
        let state = DropdownFixtureState()
        state.reduceMotion = true
        let window = try makeDropdownWindow(state: state, dark: dark)
        defer { window.close() }
        let host = try #require(window.contentView)
        try clickDropdownPoint(DropdownFixture.kindPoint(in: host), in: window)
        let panel = try await waitForDropdown("展开类型菜单") { dropdownPanel(in: window, rows: state.kindMenuRows) }
        let root = try #require(panel.contentView)
        let table = try #require(dropdownTable(in: root))
        root.layoutSubtreeIfNeeded()
        let panelLayer = try #require(root.layer)
        let first = try #require(table.rowView(atRow: 0, makeIfNecessary: true))
        let focus = try #require(first.layer?.sublayers?.first { $0.cornerRadius > 0 && $0.backgroundColor != nil })
        let frame = first.convert(focus.frame, to: root)
        let topInset = root.isFlipped ? frame.minY : root.bounds.maxY - frame.maxY
        #expect(panelLayer.cornerCurve == .circular && focus.cornerCurve == panelLayer.cornerCurve)
        #expect(frame.minX + focus.cornerRadius == panelLayer.cornerRadius)
        #expect(topInset + focus.cornerRadius == panelLayer.cornerRadius)
        try pressDropdownKey(125, "\u{f701}", in: window)
        #expect(table.selectedRow == 1 && state.kind == 0)
        let image = try NativeRowBitmap(root: root)
        let colors = ShelfColors(dark: dark, contrast: false, showBorders: false)
        #expect(image.hasRowFill(NSColor(colors.primaryContainer), at: 0, in: table))
        #expect(!image.hasRowFill(NSColor(colors.primaryContainer), at: 1, in: table))
        try pressDropdownKey(119, "\u{f72b}", in: window)
        try pressDropdownKey(124, "\u{f703}", in: window)
        #expect(table.numberOfRows == state.presets.count + 1)
        #expect(table.enclosingScrollView?.layer?.animation(forKey: "shelfDropdownLevel") == nil)
        try pressDropdownKey(53, "\u{1b}", in: window)
    }
}

@MainActor
private final class DropdownFixtureState: ObservableObject {
    @Published var vendor = 0
    @Published var kind = 0
    @Published var preset = 0
    @Published var reduceMotion = false
    var outsidePresses = 0

    let vendors: [(String, Int)]
    let kinds = [("所有类型", 0), ("效果器", 1), ("乐器", 2)]
    let presets = [("默认预设", 0), ("常用预设", 1)]
    var kindMenuRows: Int { kinds.count + 1 }

    init(vendorCount: Int = 7) {
        vendors = [("所有厂商", 0)] + (1..<vendorCount).map { ("合成厂商 \($0)", $0) }
    }
}

private struct DropdownFixture: View {
    @ObservedObject var state: DropdownFixtureState

    var body: some View {
        GeometryReader { bounds in
            ShelfMenu(title: "厂商", symbol: "building.2") {
                ShelfMenuItem.choices(state.vendors, selection: $state.vendor)
            }
            .position(x: bounds.size.width - 76, y: bounds.size.height - 45)
            ShelfMenu(title: "类型", symbol: "square.grid.2x2") {
                ShelfMenuItem.choices(state.kinds, selection: $state.kind) + [
                    .submenu("预设") { ShelfMenuItem.choices(state.presets, selection: $state.preset) }
                ]
            }
            .position(x: 76, y: bounds.size.height - 45)
            Button("其他控件") { state.outsidePresses += 1 }
                .position(x: bounds.size.width - 76, y: 38)
        }
        .shelfGlassGroup()
        .environment(\.shelfMotionOverride, state.reduceMotion)
    }

    static func vendorPoint(in host: NSView) -> NSPoint {
        windowPoint(x: host.bounds.width - 76, fromTop: host.bounds.height - 45, in: host)
    }

    static func kindPoint(in host: NSView) -> NSPoint {
        windowPoint(x: 76, fromTop: host.bounds.height - 45, in: host)
    }

    static func outsidePoint(in host: NSView) -> NSPoint {
        windowPoint(x: host.bounds.width - 76, fromTop: 38, in: host)
    }

    private static func windowPoint(x: CGFloat, fromTop: CGFloat, in host: NSView) -> NSPoint {
        host.convert(NSPoint(x: x, y: host.isFlipped ? fromTop : host.bounds.height - fromTop), to: nil)
    }
}

@MainActor
private func makeDropdownWindow(state: DropdownFixtureState, dark: Bool = false) throws -> NSWindow {
    _ = NSApplication.shared
    let visible = try #require(NSScreen.main).visibleFrame
    let size = NSSize(width: 420, height: 230)
    let frame = NSRect(x: visible.maxX - size.width - 12, y: visible.minY + 12, width: size.width, height: size.height)
    let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = NSHostingView(rootView: DropdownFixture(state: state)
        .environment(\.colorScheme, dark ? .dark : .light))
    window.makeKeyAndOrderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    return window
}

@MainActor
private func dropdownPanels(in window: NSWindow) -> [NSPanel] {
    window.childWindows?.compactMap { child in
        guard let panel = child as? NSPanel, let root = panel.contentView, dropdownTable(in: root) != nil else { return nil }
        return panel
    } ?? []
}

@MainActor
private func dropdownPanel(in window: NSWindow, rows: Int) -> NSPanel? {
    dropdownPanels(in: window).first { $0.contentView.flatMap(dropdownTable(in:))?.numberOfRows == rows }
}

@MainActor
private func dropdownTable(in view: NSView) -> NSTableView? {
    (view as? NSTableView) ?? view.subviews.lazy.compactMap(dropdownTable(in:)).first
}

@MainActor
private func waitForDropdown<Value>(_ message: Comment, result: () -> Value?) async throws -> Value {
    let deadline = ContinuousClock.now + .seconds(2)
    repeat {
        if let value = result() { return value }
        try await Task.sleep(for: .milliseconds(10))
    } while ContinuousClock.now < deadline
    return try #require(result(), message)
}

@MainActor
private func clickDropdownPoint(_ point: NSPoint, in window: NSWindow) throws {
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
        NSApplication.shared.sendEvent(event)
    }
}

@MainActor
private func pressDropdownKey(_ code: UInt16, _ text: String, in window: NSWindow) throws {
    let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
    NSApplication.shared.sendEvent(event)
}
