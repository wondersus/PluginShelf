import AppKit
import SwiftUI
import Testing
@testable import PluginShelf

@MainActor @Test func choiceRailKeepsVariableWidthSegmentsReachableInBothDirections() throws {
    var seed: UInt64 = 0x15_26_27
    func next(_ limit: Int) -> Int {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1
        return Int(seed >> 32) % limit
    }

    #expect(ShelfChoiceRail(slots: []).preview(from: .zero, to: .zero, reduceMotion: false) == nil)
    for _ in 0..<48 {
        let widths = (0..<(1 + next(10))).map { _ in 30 + CGFloat(next(240)) / 2 }
        let gap = 2 + CGFloat(next(9)) / 2
        for direction: CGFloat in [1, -1] {
            var x: CGFloat = 0
            let slots = widths.enumerated().map { index, width in
                let rect = CGRect(x: direction > 0 ? x : -x - width, y: 0, width: width, height: 26)
                x += width + gap
                return ShelfChoiceTrack.Slot(title: "\(index)", rect: rect, selected: index == 0, pressed: false, highlight: 0)
            }
            let rail = ShelfChoiceRail(slots: slots)
            let bounds = slots[0].rect.union(slots[slots.count - 1].rect)
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            for outside in [CGPoint(x: bounds.minX - 3, y: 13), CGPoint(x: bounds.maxX + 3, y: 13),
                            CGPoint(x: bounds.midX, y: -3), CGPoint(x: bounds.midX, y: 29)] {
                #expect(rail.index(at: outside) == nil)
                #expect(rail.preview(from: center, to: outside, reduceMotion: false) == nil)
                #expect(rail.preview(from: center, to: outside, reduceMotion: true) == nil)
            }

            for i in slots.indices {
                let a = slots[i].rect
                let grab = CGPoint(x: a.midX - direction * (a.width / 2 - 2), y: a.midY)
                #expect(rail.index(at: grab) == i)
                #expect(rail.preview(from: grab, to: grab, reduceMotion: false)?.frame?.midX == a.midX)
                guard i > 0 else { continue }
                let b = slots[i - 1].rect
                let start = CGPoint(x: b.midX, y: b.midY)
                // A subpixel rounding gap must never jump to an unrelated endpoint.
                let edge = b.midX + direction * b.width / 2
                #expect(rail.index(at: CGPoint(x: edge + direction * gap / 4, y: 13)) == i - 1)
                #expect(rail.index(at: CGPoint(x: edge + direction * gap * 0.75, y: 13)) == i)
                for step in 0...8 {
                    let point = CGPoint(x: b.midX + (a.midX - b.midX) * CGFloat(step) / 8, y: 13)
                    let sample = try #require(rail.preview(from: start, to: point, reduceMotion: false))
                    let lens = try #require(sample.frame)
                    let reduced = rail.preview(from: start, to: point, reduceMotion: true)
                    #expect(reduced?.target == sample.target && reduced?.frame == nil)
                    #expect(sample.target == i - 1 || sample.target == i)
                    #expect(abs(lens.midX - point.x) < 0.001)
                    #expect(lens.width >= min(a.width, b.width) && lens.width <= max(a.width, b.width) + 6)
                }
            }
        }
    }
}

@Test func menuFocusSkipsDisabledItemsAndFallsBackToBackOnlyWhenNeeded() {
    #expect(ShelfMenuItem.initialFocus(in: []) == nil)
    #expect(ShelfMenuItem.initialFocus(in: [.submenu("子菜单") { [] }]) == 0)
    // Exhaust all enabled and selected combinations, with and without a back row.
    for mask in 0..<64 {
        var items: [ShelfMenuItem] = [.heading("分组"), .divider]
        let enabled = (0..<3).filter { mask & (1 << $0) != 0 }
        let isSelected = { (index: Int) in mask & (8 << index) != 0 }
        for index in 0..<3 {
            items.append(.action("\(index)", selected: isSelected(index), enabled: enabled.contains(index)) {})
        }
        let expected = enabled.first(where: isSelected) ?? enabled.first
        #expect(ShelfMenuItem.initialFocus(in: items) == expected.map { $0 + 2 })
        items.insert(.back("返回"), at: 0)
        #expect(ShelfMenuItem.initialFocus(in: items) == (expected.map { $0 + 3 } ?? 0))
    }
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func menuCanReturnFromALongerSubmenuDuringLayout() async throws {
    _ = NSApplication.shared
    let menu = ShelfMenu(title: "筛选", symbol: "line.3.horizontal.decrease") {
        [.action("禁用", selected: true, enabled: false) {}, .action("可选") {},
         .submenu("更多") { [.heading("说明"), .divider, .action("禁用", enabled: false) {}] }]
    }
    let host = NSHostingView(rootView: menu.environment(\.shelfMotionOverride, false))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 120),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.center()
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }
    host.layoutSubtreeIfNeeded()
    let point = host.convert(NSPoint(x: host.bounds.midX, y: host.bounds.midY), to: nil)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
        NSApp.sendEvent(event)
    }
    let deadline = ContinuousClock.now + .seconds(2)
    while !ShelfMenu.isPresented(in: window), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    func findTable(in view: NSView) -> NSTableView? {
        (view as? NSTableView) ?? view.subviews.lazy.compactMap(findTable(in:)).first
    }
    let panel = try #require(window.childWindows?.first { $0 is NSPanel })
    let table = try #require(panel.contentView.flatMap(findTable(in:)))
    func press(_ row: Int) throws {
        let cell = try #require(table.view(atColumn: 0, row: row, makeIfNecessary: true))
        try #require(cell.accessibilityPerformPress())
        panel.contentView?.layoutSubtreeIfNeeded()
    }
    #expect(table.selectedRow == 1)
    for _ in 0..<3 {
        try press(2)
        #expect(table.numberOfRows == 4 && table.selectedRow == 0)
        try press(0)
        #expect(table.numberOfRows == 3 && table.selectedRow == 2)
    }
}
