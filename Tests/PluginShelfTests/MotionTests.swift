import AppKit
import SwiftUI
import Testing
@testable import PluginShelf

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func pageArrivalUsesOneCompositorFadeAndStopsForReducedMotion() async throws {
    _ = NSApplication.shared
    let state = MotionState()
    let host = NSHostingView(rootView: ArrivalFixture(state: state))
    let window = motionWindow(containing: host, size: NSSize(width: 150, height: 88))
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(120))

    func surface(in view: NSView) -> ShelfArrival<Int>.Surface? {
        (view as? ShelfArrival<Int>.Surface) ?? view.subviews.lazy.compactMap(surface).first
    }

    let overlay = try #require(surface(in: host))
    let layer = try #require(overlay.layer)
    let key = ShelfMotion.pageArrivalKey
    let origin = overlay.frame.origin
    #expect(layer.animation(forKey: key) == nil)
    #expect(overlay.hitTest(.zero) == nil)

    state.step = 1
    for _ in 0..<6 {
        if layer.animation(forKey: key) != nil { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let first = try #require(layer.animation(forKey: key) as? CABasicAnimation)
    #expect(first.keyPath == #keyPath(CALayer.opacity) && first.duration == 0.12)
    state.step = 2
    try await Task.sleep(for: .milliseconds(25))
    #expect(layer.animation(forKey: key)?.beginTime == first.beginTime)
    #expect(overlay.frame.origin == origin)

    state.reduceMotion = true
    try await Task.sleep(for: .milliseconds(35))
    #expect(layer.animation(forKey: key) == nil)
    state.step = 0
    try await Task.sleep(for: .milliseconds(35))
    #expect(layer.animation(forKey: key) == nil && layer.opacity == 0)
    let bitmap = try NativeRowBitmap(root: host).bitmap
    #expect((0..<bitmap.pixelsHigh).contains { y in
        (bitmap.sRGBColorAt(x: bitmap.pixelsWide / 2, y: y)?.redComponent ?? 0) > 0.9
    })
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func sidebarHighlightSlidesAsOneShapeAndSnapsWithReducedMotion() async throws {
    _ = NSApplication.shared
    let state = MotionState()
    let host = NSHostingView(rootView: SidebarMotionFixture(state: state))
    let window = motionWindow(containing: host, size: NSSize(width: 200, height: 375))
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(130))

    func highlightView(in view: NSView) -> SidebarHighlightView? {
        (view as? SidebarHighlightView) ?? view.subviews.lazy.compactMap(highlightView).first
    }

    let highlight = try #require(highlightView(in: host)).selectionLayer
    let animationKey = SidebarHighlightView.animationKey
    func highlightCenter(dark: Bool = true) throws -> CGFloat {
        let bitmap = try NativeRowBitmap(root: host).bitmap
        let palette = ShelfColors(dark: dark, contrast: false, showBorders: false)
        let fill = try #require(NSColor(palette.sidebarSelection).usingColorSpace(.sRGB))
        let x = bitmap.pixelsWide * 4 / 5
        let painted = (0..<bitmap.pixelsHigh).filter { y in
            guard let pixel = bitmap.sRGBColorAt(x: x, y: y) else { return false }
            return max(abs(pixel.redComponent - fill.redComponent), abs(pixel.greenComponent - fill.greenComponent),
                       abs(pixel.blueComponent - fill.blueComponent)) < 0.055
        }
        let first = try #require(painted.first)
        let last = try #require(painted.last)
        #expect(last - first + 1 == painted.count, "The sidebar must have one continuous selection band.")
        return CGFloat(first + last) / 2 * host.bounds.height / CGFloat(bitmap.pixelsHigh)
    }

    let start = try highlightCenter()
    let startPosition = highlight.position.y
    state.destination = .receipts
    try await Task.sleep(for: .milliseconds(40))
    let adjacent = try #require(highlight.animation(forKey: animationKey) as? CABasicAnimation)
    #expect(adjacent.duration < 0.14, "Adjacent rows should settle sooner than a full sidebar traversal.")
    state.destination = .library
    try await Task.sleep(for: .milliseconds(180))
    state.destination = .snapshots
    var frames: [CGFloat] = []
    for _ in 0..<9 {
        try await Task.sleep(for: .milliseconds(17))
        frames.append(highlight.presentation()?.position.y ?? highlight.position.y)
    }
    try await Task.sleep(for: .milliseconds(140))
    let end = try highlightCenter()
    let endPosition = highlight.position.y
    let lower = min(startPosition, endPosition)
    let upper = max(startPosition, endPosition)
    print("SHELF_MOTION sidebar-travel-pt \(frames.map { abs($0 - startPosition) })")
    #expect(end > start + 120)
    #expect(frames.contains { $0 > lower + 3 && $0 < upper - 3 })

    state.destination = .library
    var intermediate: CGFloat?
    for _ in 0..<10 {
        try await Task.sleep(for: .milliseconds(10))
        if let y = highlight.presentation()?.position.y, y > lower + 6, y < upper - 6 {
            intermediate = y
            break
        }
    }
    let beforeRetarget = try #require(intermediate)
    state.destination = .receipts
    try await Task.sleep(for: .milliseconds(30))
    let retargeted = try #require(highlight.animation(forKey: animationKey) as? CABasicAnimation)
    let from = try #require(retargeted.fromValue as? NSValue).pointValue.y
    #expect(abs(from - beforeRetarget) < 55 && abs(from - startPosition) > 3)

    window.appearance = NSAppearance(named: .aqua)
    window.setContentSize(NSSize(width: 245, height: 375))
    try await Task.sleep(for: .milliseconds(95))
    #expect(highlight.animation(forKey: animationKey) == nil)
    #expect(try highlightCenter(dark: false) > start + 20)

    state.destination = .vault
    try await Task.sleep(for: .milliseconds(40))
    #expect(highlight.animation(forKey: animationKey) != nil)
    state.reduceMotion = true
    try await Task.sleep(for: .milliseconds(40))
    #expect(highlight.animation(forKey: animationKey) == nil)
    state.destination = .library
    try await Task.sleep(for: .milliseconds(45))
    #expect(highlight.animation(forKey: animationKey) == nil)
    #expect(abs(try highlightCenter(dark: false) - start) <= 0.7)
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func selectedRowsFadeOnTheVisibleLayerAndClearOnReuse() async throws {
    _ = NSApplication.shared
    let state = MotionState()
    let host = NSHostingView(rootView: SelectionFixture(state: state))
    let window = motionWindow(containing: host, size: NSSize(width: 490, height: 245))
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(170))

    func tables(_ view: NSView) -> [NSTableView] {
        if let table = view as? NSTableView { return [table] }
        return view.subviews.flatMap(tables)
    }

    func fade(_ table: NSTableView, row: Int) -> CABasicAnimation? {
        animatedBackdrop(table, row: row)?.animation(forKey: ShelfRowHighlight.animationKey) as? CABasicAnimation
    }

    func animatedBackdrop(_ table: NSTableView, row: Int) -> CALayer? {
        let rowView = table.rowView(atRow: row, makeIfNecessary: false)
        return rowView?.layer?.sublayers?.first { $0.animation(forKey: ShelfRowHighlight.animationKey) != nil }
    }

    func waitForFade(_ table: NSTableView, row: Int, toward target: Double) async throws -> CABasicAnimation {
        func matchingFade() -> CABasicAnimation? {
            guard let animation = fade(table, row: row),
                  (animation.toValue as? NSNumber)?.doubleValue == target else { return nil }
            return animation
        }
        let deadline = ContinuousClock.now + .milliseconds(70)
        while ContinuousClock.now < deadline {
            if let animation = matchingFade() { return animation }
            try await Task.sleep(for: .milliseconds(5))
        }
        return try #require(matchingFade(), "Row fade toward \(target) in \(table.tableColumns[0].title)")
    }

    let lists = tables(host)
    let native = try #require(lists.first { $0.tableColumns.first?.title == "Native" })
    let swiftUI = try #require(lists.first { $0.tableColumns.first?.title == "SwiftUI" })
    for table in [native, swiftUI] {
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        let actual = try await waitForFade(table, row: 1, toward: 1)
        #expect(actual.keyPath == "opacity")
        #expect(actual.duration == ShelfMotion.rowDuration)
        #expect((actual.fromValue as? NSNumber)?.doubleValue == 0.58)
        let originalBackdrop = try #require(animatedBackdrop(table, row: 1))

        table.deselectRow(1)
        let departure = try await waitForFade(table, row: 1, toward: 0)
        #expect(departure.duration < actual.duration)
        let visibleOpacity = originalBackdrop.presentation()?.opacity
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        let returnFade = try await waitForFade(table, row: 1, toward: 1)
        #expect(animatedBackdrop(table, row: 1) === originalBackdrop)
        if let visibleOpacity, let restart = (returnFade.fromValue as? NSNumber)?.doubleValue {
            #expect(abs(restart - Double(visibleOpacity)) < 0.45, "Reversing selection should resume from the visible opacity.")
        }

        table.deselectRow(1)
        _ = try await waitForFade(table, row: 1, toward: 0)
        let releaseDeadline = ContinuousClock.now + .milliseconds(260)
        while originalBackdrop.superlayer != nil && ContinuousClock.now < releaseDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(originalBackdrop.superlayer == nil, "A completed departure must release its backdrop before row reuse.")

        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        _ = try await waitForFade(table, row: 1, toward: 1)
        table.scrollRowToVisible(32)
        try await Task.sleep(for: .milliseconds(25))
        #expect(fade(table, row: 32) == nil, "A recycled row must not inherit the old fade.")
        table.scrollRowToVisible(0)
    }

    state.reduceMotion = true
    try await Task.sleep(for: .milliseconds(80))
    for table in [native, swiftUI] {
        table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
    }
    try await Task.sleep(for: .milliseconds(45))
    let fill = NSColor(ShelfColors(dark: true, contrast: false, showBorders: false).rowSelection)
    let image = try NativeRowBitmap(root: host)
    for table in [native, swiftUI] {
        #expect(fade(table, row: 2) == nil)
        #expect(image.hasRowFill(fill, at: 2, in: table))
        #expect(!image.hasRowFill(fill, at: 1, in: table))
    }
    window.appearance = NSAppearance(named: .aqua)
    try await Task.sleep(for: .milliseconds(140))
    let lightFill = NSColor(ShelfColors(dark: false, contrast: false, showBorders: false).rowSelection)
    let light = try NativeRowBitmap(root: host)
    for table in [native, swiftUI] {
        #expect(light.hasRowFill(lightFill, at: 2, in: table))
        #expect(!light.hasRowFill(lightFill, at: 1, in: table))
    }
}

@MainActor
private func motionWindow(containing view: NSView, size: NSSize) -> NSWindow {
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable],
                          backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .darkAqua)
    window.isReleasedWhenClosed = false
    window.contentView = view
    window.makeKeyAndOrderFront(nil)
    return window
}

@Observable
private final class MotionState {
    var step = 0
    var destination = Page.library
    var reduceMotion = false
    var native = Set<String>()
    var swiftUI: String?
}

private struct SidebarMotionFixture: View {
    let state: MotionState

    var body: some View {
        ShelfSidebarNavigation(selected: state.destination) { state.destination = $0 }
            .background(Color.black)
            .environment(\.shelfMotionOverride, state.reduceMotion)
    }
}

private struct ArrivalFixture: View {
    let state: MotionState

    var body: some View {
        Rectangle()
            .fill([Color.red, .green, .blue][state.step])
            .frame(width: 55, height: 18)
            .shelfArrival(on: state.step)
            .padding(.top, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color.black)
            .environment(\.shelfMotionOverride, state.reduceMotion)
    }
}

private struct SelectionFixture: View {
    private struct Row: Identifiable, Equatable { let id: String }

    @Bindable var state: MotionState
    @Environment(\.shelfColors) private var colors
    private let rows = (0..<40).map { Row(id: "Row \($0)") }
    @State private var order = KeyPathComparator(\Row.id)

    var body: some View {
        HStack {
            ShelfNativeTable(rows: rows, selection: $state.native, sort: $order,
                             columns: [.init(id: "native", title: "Native", minWidth: 110, width: 205, sort: order,
                                             content: { .init(title: $0.id) })],
                             colors: colors, protectedPaths: [], menuItems: { _, _ in [] }, open: { _ in })
            Table(rows, selection: $state.swiftUI) {
                TableColumn("SwiftUI") { row in
                    Text(row.id).modifier(ShelfRowSelection(selected: row.id == state.swiftUI))
                }
            }
            .tableStyle(.inset)
            .alternatingRowBackgrounds(.disabled)
            .scrollContentBackground(.hidden)
        }
        .background(colors.panel)
        .environment(\.shelfMotionOverride, state.reduceMotion)
    }
}
