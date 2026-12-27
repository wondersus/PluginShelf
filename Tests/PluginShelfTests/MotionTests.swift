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
        let reusedFade = fade(table, row: 32)
        #expect(reusedFade == nil, "\(table.tableColumns[0].title) 复用行不应保留上一行的动画，目标透明度 \(String(describing: reusedFade?.toValue))")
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

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func formatChoicesRetargetOneHighlightAndRespectReducedMotion() async throws {
    _ = NSApplication.shared
    let state = MotionState()
    let host = NSHostingView(rootView: ChoiceFixture(state: state))
    let window = motionWindow(containing: host, size: NSSize(width: 540, height: 86))
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(140))

    func track(in view: NSView) -> ShelfChoiceTrack.Track? {
        (view as? ShelfChoiceTrack.Track) ?? view.subviews.lazy.compactMap(track).first
    }

    let strip = try #require(track(in: host))
    let indicator = strip.selection
    let key = ShelfChoiceTrack.Track.animationKey
    let start = try #require(indicator.path?.boundingBoxOfPath)
    let size = strip.frame.size
    #expect(strip.hitTest(.zero) == nil && indicator.animation(forKey: key) == nil)
    #expect(start.width > 60 && abs(start.minX) <= 1)

    state.step = 6
    var intermediate: CGFloat?
    for _ in 0..<15 {
        try await Task.sleep(for: .milliseconds(8))
        if let frame = indicator.presentation()?.path?.boundingBoxOfPath,
           frame.minX > start.maxX, frame.maxX < size.width - 25 {
            intermediate = frame.midX
            break
        }
    }
    let turningPoint = try #require(intermediate)
    let far = try #require(indicator.path?.boundingBoxOfPath)
    #expect(abs(far.maxX - size.width) < 1 && far.width < start.width)
    state.step = 1
    try await Task.sleep(for: .milliseconds(30))
    #expect(indicator.animationKeys() == [key])
    let redirected = try #require(indicator.presentation()?.path?.boundingBoxOfPath)
    #expect(redirected.midX < far.midX && redirected.midX > start.midX)
    #expect(turningPoint > start.maxX && strip.frame.size == size)

    state.reduceMotion = true
    try await Task.sleep(for: .milliseconds(60))
    #expect(indicator.animation(forKey: key) == nil)
    let short = try #require(indicator.path?.boundingBoxOfPath)
    #expect(short.width < start.width && short.minX > start.maxX)
    state.step = 0
    try await Task.sleep(for: .milliseconds(50))
    #expect(indicator.animation(forKey: key) == nil && indicator.path?.boundingBoxOfPath == start)
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func formatChoiceDragTracksInBetweenSlotsAndCommitsOnlyOnRelease() async throws {
    _ = NSApplication.shared
    let state = MotionState()
    var commits = [Int]()
    let host = NSHostingView(rootView: ChoiceFixture(state: state) { commits.append($0) })
    let window = motionWindow(containing: host, size: NSSize(width: 540, height: 86))
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(150))
    func findTrack(_ view: NSView) -> ShelfChoiceTrack.Track? {
        (view as? ShelfChoiceTrack.Track) ?? view.subviews.lazy.compactMap(findTrack).first
    }
    let track = try #require(findTrack(host))
    let initial = try #require(track.selection.path?.boundingBoxOfPath)
    let labels = try #require(track.layer?.sublayers?.compactMap { $0 as? CATextLayer })
    let positions = labels.map(\.position)
    #expect(positions.count == ChoiceFixture.choices.count && positions.first?.x == initial.midX)
    let end = track.bounds.maxX - 18
    func send(_ type: NSEvent.EventType, _ x: CGFloat, dy: CGFloat = 0) async throws {
        let p = track.convert(NSPoint(x: x, y: track.bounds.midY + dy), to: nil)
        let event = try #require(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
        window.sendEvent(event)
        try await Task.sleep(for: .milliseconds(44))
    }

    try await send(.leftMouseDown, initial.midX)
    for x: CGFloat in [120, 165, 172, 231, 198] {
        try await send(.leftMouseDragged, x)
        let frame = try #require(track.selection.path?.boundingBoxOfPath)
        #expect(abs(frame.midX - x) < 1 && !frame.isEmpty)
        #expect(commits.isEmpty && state.step == 0)
    }
    if let folder = ProcessInfo.processInfo.environment["PLUGIN_SHELF_PREVIEW_DIRECTORY"] {
        let image = try await NativeRowBitmap(window: window)
        try image.bitmap.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: folder).appendingPathComponent("format-drag.png"))
    }
    try await send(.leftMouseDragged, end)
    try await send(.leftMouseUp, end)
    #expect(commits == [6] && state.step == 6)
    #expect(labels.map(\.position) == positions)
    #expect(!track.selection.isHidden && track.subviews.allSatisfy(\.isHidden))
    try await send(.leftMouseDown, end)
    try await send(.leftMouseDragged, initial.midX)
    try await send(.leftMouseUp, initial.midX, dy: 34)
    #expect(commits == [6] && state.step == 6)
    state.reduceMotion = true
    try await send(.leftMouseDown, initial.midX)
    try await send(.leftMouseUp, initial.midX)
    #expect(commits == [6, 0] && track.selection.path?.boundingBoxOfPath == initial)
    try await send(.leftMouseDown, initial.midX)
    try await send(.leftMouseDragged, end)
    #expect(track.selection.animationKeys()?.isEmpty != false && commits.count == 2)
    try await send(.leftMouseUp, end)
    #expect(commits == [6, 0, 6])
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func nativeFormatTabsCommitOneDragAndCancelOutsideTheTrack() async throws {
    guard #available(macOS 27, *) else { return }
    _ = NSApplication.shared
    let state = MotionState()
    var commits = [Int]()
    let selection = Binding(get: { state.step }, set: { state.step = $0; commits.append($0) })
    let host = NSHostingView(rootView: ShelfChoices(selection: selection, label: "格式", choices: ChoiceFixture.choices)
        .environment(\.shelfMotionOverride, false))
    let window = motionWindow(containing: host, size: NSSize(width: 680, height: 86))
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(150))

    let control = try #require(fixtureSegments(in: host) { _ in true })
    try #require(control.responds(to: NSSelectorFromString("role")))
    #expect((control.value(forKey: "role") as? NSNumber)?.intValue == 1)
    #expect(control.trackingMode == .selectOne && control.controlSize == .large)
    #expect(control.segmentDistribution == .fillProportionally)
    try #require(control.segmentCount == ChoiceFixture.choices.count)
    for (title, index) in ChoiceFixture.choices {
        #expect(control.label(forSegment: index) == title && control.image(forSegment: index) == nil)
    }
    let bounds = control.bounds
    let first = NSPoint(x: bounds.minX + 20, y: bounds.midY)
    let middle = NSPoint(x: bounds.midX, y: bounds.midY)
    let last = NSPoint(x: bounds.maxX - 20, y: bounds.midY)
    try trackFixtureSegment(control, from: first, through: [middle, last], to: last)
    try await Task.sleep(for: .milliseconds(100))
    #expect(commits == [6] && state.step == 6 && control.selectedSegment == 6)
    let outside = NSPoint(x: first.x, y: bounds.maxY + 45)
    try trackFixtureSegment(control, from: last, through: [middle, first, outside], to: outside)
    try await Task.sleep(for: .milliseconds(160))
    #expect(commits == [6] && state.step == 6 && control.selectedSegment == 6)
    try trackFixtureSegment(control, from: last, through: [middle, first], to: first)
    #expect(commits == [6, 0] && state.step == 0 && control.selectedSegment == 0)
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func formatChoiceHoverChangesOnlyTheFillOfTheExistingOutline() throws {
    _ = NSApplication.shared
    let colors = ShelfColors(dark: true, contrast: false, showBorders: false)
    let titles = ["全部格式", "AU", "VST2", "VST3", "AAX", "CLAP", "RTAS"]
    let widths: [CGFloat] = [82, 50, 64, 64, 57, 66, 66]
    func slots(hover: Int? = nil) -> [ShelfChoiceTrack.Slot] {
        var x: CGFloat = 0
        return titles.indices.map { index in
            let rect = CGRect(x: x, y: 0, width: widths[index], height: 34)
            x = rect.maxX + 2
            return .init(title: titles[index], rect: rect, selected: index == 0,
                         pressed: false, highlight: index == hover ? 0.08 : 0)
        }
    }
    let items = slots()
    let size = CGSize(width: try #require(items.last).rect.maxX, height: 34)
    let track = ShelfChoiceTrack.Track(frame: CGRect(origin: .zero, size: size))
    let window = motionWindow(containing: track, size: size)
    defer { window.close() }
    track.update(items, colors: colors, reduceMotion: false)
    let layers = try #require(track.layer?.sublayers)
    for index in [0, 1, 3, 6] {
        let surface = try #require(index == 0 ? track.selection : layers.compactMap { $0 as? CAShapeLayer }.first {
            $0.path?.boundingBoxOfPath == items[index].rect
        })
        let outline = try #require(surface.path)
        let normal = surface.fillColor
        let hovered = slots(hover: index)
        track.update(hovered, colors: colors, reduceMotion: false)
        #expect(surface.fillColor != normal && surface.path == outline)
        #expect(surface.animationKeys() == ["fillColor"])
        track.update(hovered, colors: colors, reduceMotion: true)
        #expect(surface.animationKeys()?.isEmpty != false)
        if index == 3, let directory = ProcessInfo.processInfo.environment["PLUGIN_SHELF_PREVIEW_DIRECTORY"] {
            let image = try NativeRowBitmap(root: track).bitmap
            let png = try #require(image.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("format-hover.png"))
        }
        track.update(items, colors: colors, reduceMotion: true)
        #expect(surface.fillColor == normal && surface.path == outline)
    }
}

private struct ChoiceFixture: View {
    static let choices = [("全部格式", 0), ("AU", 1), ("VST2", 2), ("VST3", 3), ("AAX", 4), ("CLAP", 5), ("RTAS", 6)]
    @Bindable var state: MotionState
    var didCommit: (Int) -> Void = { _ in }

    var body: some View {
        let selection = Binding(get: { state.step }, set: { state.step = $0; didCommit($0) })
        ShelfLegacyChoices(selection: selection, label: "格式", choices: Self.choices)
            .fixedSize()
            .environment(\.shelfMotionOverride, state.reduceMotion)
    }
}
