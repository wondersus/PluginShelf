import AppKit
import InstallerShelfCore
import InstallerShelfWorkflow
import SwiftUI
import Testing
import Vision
@testable import PluginShelf
@testable import RackCore

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_NATIVE_UI"] == "1"))
func sidebarBackgroundTracksAllDestinationsAndProgrammaticNavigation() async throws {
    _ = NSApplication.shared
    let files = FileManager.default
    let fixture = files.temporaryDirectory.appendingPathComponent("PluginShelf-sidebar-" + UUID().uuidString)
    try files.createDirectory(at: fixture, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: fixture) }
    let suite = "test.PluginShelf.sidebar." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = Model(layout: Layout(user: fixture.appendingPathComponent("UserLibrary"),
                                     system: fixture.appendingPathComponent("SystemLibrary"),
                                     store: fixture.appendingPathComponent("State")), defaults: defaults)
    model.inventoryReady = true
    model.receiptReady = true
    let installers = ShelfModel(store: ShelfStore(locations: ShelfLocations(downloads: fixture,
                                                                           stateDirectory: fixture.appendingPathComponent("Installers"))))
    let host = NSHostingView(rootView: MainView().environment(model).environmentObject(installers)
        .defaultAppStorage(defaults).environment(\.locale, Locale(identifier: "zh_CN")))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 680),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.appearance = NSAppearance(named: .darkAqua)
    window.makeKeyAndOrderFront(nil)
    defer { window.close() }
    try await Task.sleep(for: .milliseconds(350))

    let pages: [Page] = [.library, .receipts, .installers, .vault, .snapshots]
    func capture() throws -> NSBitmapImageRep {
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap
    }

    func verify(_ page: Page, dark: Bool, snapshotName: String? = nil, expectsFocus: Bool = false) async throws {
        try #require(model.page == page)
        var bitmap = try capture()
        let image = try #require(bitmap.cgImage)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        let labels = (request.results ?? []).filter { $0.boundingBox.midX * host.bounds.width < 174 }
        let expected = NSColor(ShelfColors(dark: dark, contrast: false, showBorders: false).sidebarSelection)
        let srgb = try #require(expected.usingColorSpace(.sRGB))
        let x = Int(145 / host.bounds.width * Double(bitmap.pixelsWide))
        func isSelected(y: Int) -> Bool {
            guard let pixel = bitmap.sRGBColorAt(x: x, y: y) else { return false }
            return abs(pixel.redComponent - srgb.redComponent) < 0.06
                && abs(pixel.greenComponent - srgb.greenComponent) < 0.06
                && abs(pixel.blueComponent - srgb.blueComponent) < 0.06
        }
        var rows: [(page: Page, y: Int)] = []
        for destination in pages {
            let matching = labels.first { $0.topCandidates(1).first?.string.hasSuffix(destination.rawValue) == true }
            let label = try #require(matching, "侧栏标签 \(destination.rawValue)")
            let y = Int((1 - label.boundingBox.midY) * Double(bitmap.pixelsHigh))
            rows.append((destination, y))
        }
        func selectedPages() -> [Page] { rows.filter { isSelected(y: $0.y) }.map(\.page) }
        let deadline = ContinuousClock.now + .milliseconds(220)
        while selectedPages() != [page] && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
            bitmap = try capture()
        }
        let highlights = selectedPages()
        #expect(highlights == [page], "页面 \(page.rawValue)，高亮 \(highlights.map(\.rawValue))")

        if expectsFocus {
            let position = try #require(rows.first { $0.page == page }?.y)
            let scale = Double(bitmap.pixelsWide) / host.bounds.width
            let ink = try #require(NSColor(ShelfColors(dark: dark, contrast: false, showBorders: false)
                .onSidebarSelection).usingColorSpace(.sRGB))
            let hasFocusMark = (Int(10 * scale)..<Int(17 * scale)).contains { px in
                guard let color = bitmap.sRGBColorAt(x: px, y: position) else { return false }
                return abs(color.redComponent - ink.redComponent) < 0.06
                    && abs(color.greenComponent - ink.greenComponent) < 0.06
                    && abs(color.blueComponent - ink.blueComponent) < 0.06
            }
            #expect(hasFocusMark, "键盘焦点随选中项移动时应可见")
        }

        var focusBlue = 0
        let xScale = Double(bitmap.pixelsWide) / host.bounds.width
        let half = Int(8 * Double(bitmap.pixelsHigh) / host.bounds.height)
        for (_, y) in rows {
            for px in Int(3 * xScale)..<Int(14 * xScale) {
                for py in (y - half)..<(y + half) {
                    guard let p = bitmap.sRGBColorAt(x: px, y: py) else { continue }
                    if p.blueComponent - p.redComponent > 0.25 && p.blueComponent - p.greenComponent > 0.13 {
                        focusBlue += 1
                    }
                }
            }
        }
        #expect(focusBlue == 0, "侧栏出现 \(focusBlue) 个蓝色焦点边框像素")
        if let snapshotName, let directory = ProcessInfo.processInfo.environment["PLUGIN_SHELF_PREVIEW_DIRECTORY"] {
            let url = URL(fileURLWithPath: directory).appendingPathComponent(snapshotName)
            if let data = bitmap.representation(using: .png, properties: [:]) { try data.write(to: url) }
        }
    }

    try await verify(.library, dark: true)
    model.page = .receipts
    try await Task.sleep(for: .milliseconds(260))
    try await verify(.receipts, dark: true, snapshotName: "sidebar-receipts-dark.png")

    let installerButton = try await fixtureButtonPoint(Page.installers.rawValue, in: window, leading: 174)
    let outsideSidebar = NSPoint(x: installerButton.x + 230, y: installerButton.y)
    func sendMouse(_ type: NSEvent.EventType, at point: NSPoint) throws {
        let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 11, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
        window.sendEvent(event)
    }
    let beforePress = try capture()
    try sendMouse(.leftMouseDown, at: installerButton)
    try await Task.sleep(for: .milliseconds(45))
    #expect(model.page == .receipts, "按下时应保留已选页面")
    let pressed = try capture()
    let local = host.convert(installerButton, from: nil)
    let y = Int((host.isFlipped ? local.y : host.bounds.height - local.y)
                * Double(pressed.pixelsHigh) / host.bounds.height)
    let scale = Double(pressed.pixelsWide) / host.bounds.width
    for x in Int(10 * scale)..<Int(17 * scale) {
        #expect(pressed.sRGBColorAt(x: x, y: y) == beforePress.sRGBColorAt(x: x, y: y), "鼠标按下时不应显示左侧竖标")
    }
    try sendMouse(.leftMouseDragged, at: outsideSidebar)
    try sendMouse(.leftMouseUp, at: outsideSidebar)
    try await verify(.receipts, dark: true)

    for page in [Page.installers, .vault, .snapshots, .library, .receipts] {
        try await pressFixtureButton(page.rawValue, in: window, leading: 174)
        try await Task.sleep(for: .milliseconds(250))
        try await verify(page, dark: true)
    }

    let down = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, characters: "\u{f701}",
                                           charactersIgnoringModifiers: "\u{f701}", isARepeat: false, keyCode: 125))
    window.sendEvent(down)
    try await Task.sleep(for: .milliseconds(240))
    try await verify(.installers, dark: true, expectsFocus: true)
    model.page = .receipts
    window.appearance = NSAppearance(named: .aqua)
    try await Task.sleep(for: .milliseconds(250))
    try await verify(.receipts, dark: false, snapshotName: "sidebar-receipts-light.png")
    model.focusLibrarySearch()
    try await Task.sleep(for: .milliseconds(250))
    try await verify(.library, dark: false)

    for page in [Page.installers, .snapshots, .receipts, .vault, .library, .installers] {
        model.page = page
        try await Task.sleep(for: .milliseconds(45))
        #expect(model.page == page)
    }
    try await Task.sleep(for: .milliseconds(270))
    try await verify(.installers, dark: false)
}
