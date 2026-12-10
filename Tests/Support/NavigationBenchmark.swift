import AppKit
import Darwin
import Dispatch
import InstallerShelfCore
import InstallerShelfWorkflow
import QuartzCore
import SwiftUI
import Vision
@testable import PluginShelf
@testable import RackCore

@main
@MainActor
private enum NavigationBenchmark {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = NavigationProbe()
        app.delegate = delegate
        app.run()
    }
}

@MainActor
private final class NavigationProbe: NSObject, NSApplicationDelegate {
    private struct Action: Codable {
        let scenario: String
        let page: String
        let input: Double
        let dispatchMs: Double
        var readyMs: Double? = nil
        let delivered: Bool
    }

    private struct Tick: Codable {
        let callback: Double
        let displayTime: Double
        let refreshInterval: Double
    }

    private struct MemorySample: Codable {
        let stage: String
        let page: String?
        let elapsedSeconds: Double
        let physicalFootprintBytes: UInt64
        let residentBytes: UInt64
        let visibleTables: Int
        let hiddenTables: Int
    }

    private struct PressureEvent: Codable {
        let elapsedSeconds: Double
        let warning: Bool
        let critical: Bool
    }

    private struct MemoryProfile: Codable {
        let input: String
        let idleSeconds: Int
        let samples: [MemorySample]
        let pressureEvents: [PressureEvent]
    }

    private var model: Model?
    private var window: NSWindow?
    private var targetCounts: [Page: Int] = [:]
    private var activePage: Page?
    private var displayLink: CADisplayLink?
    private var ticks: [Tick] = []
    private var actions: [Action] = []
    private var pressureSource: DispatchSourceMemoryPressure?
    private var pressureEvents: [PressureEvent] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do {
                try await run()
                NSApp.terminate(nil)
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(EXIT_FAILURE)
            }
        }
    }

    private func run() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let rounds = Int(CommandLine.arguments[2]) ?? 3
        let output = URL(fileURLWithPath: CommandLine.arguments[3])
        // Opt in with PLUGIN_SHELF_MEMORY_IDLE_SECONDS=8 when running navigation-benchmark.py.
        // The memory profile uses the same route without initializing Vision for click calibration.
        let idleSeconds: Int?
        if let setting = ProcessInfo.processInfo.environment["PLUGIN_SHELF_MEMORY_IDLE_SECONDS"] {
            guard let seconds = Int(setting), (1...15).contains(seconds) else {
                throw ShelfError("PLUGIN_SHELF_MEMORY_IDLE_SECONDS must be between 1 and 15.")
            }
            idleSeconds = seconds
        } else {
            idleSeconds = nil
        }
        let began = CACurrentMediaTime()
        var memorySamples: [MemorySample] = []
        let suite = "PluginShelf.NavigationBenchmark." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw ShelfError("Could not create test preferences.") }
        defer {
            displayLink?.invalidate()
            pressureSource?.cancel()
            window?.close()
            defaults.removePersistentDomain(forName: suite)
        }
        let layout = RackCore.Layout(user: root.appendingPathComponent("User"), system: root.appendingPathComponent("System"),
                                     applications: root.appendingPathComponent("Apps"), store: root.appendingPathComponent("State"))
        let downloads = root.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        for index in 0..<1500 {
            try Data("fixture".utf8).write(to: downloads.appendingPathComponent("Installer \(index).dmg"))
        }
        let model = Model(layout: layout, defaults: defaults)
        self.model = model
        let date = Date(timeIntervalSince1970: 1_760_000_000)
        var plugins: [Plugin] = []
        for index in 0..<3_600 {
            let format = Format.allCases[index % Format.allCases.count]
            let name = ["Compressor", "Delay", "Reverb", "Keys"][index % 4] + " \(index)"
            plugins.append(Plugin(path: "/Benchmark/\(name).\(format.suffix)", name: name,
                format: format, scope: "当前用户", version: "1.0", bundleID: "test.navigation.\(index)",
                modified: date, link: false))
        }
        model.inventory.plugins = plugins
        model.inventoryReady = true
        model.baseline = Snapshot(Array(plugins.prefix(1_800)))
        model.receipts = (0..<420).map {
            Receipt(id: "org.pluginshelf.benchmark.\($0)", version: "1.0", date: date, base: "/",
                    plugins: [plugins[$0].path])
        }
        model.receiptReady = true
        let vaultRoot = layout.root(.vst3, user: true)
        try FileManager.default.createDirectory(at: vaultRoot, withIntermediateDirectories: true)
        let candidates = try (0..<72).map { index in
            let bundle = vaultRoot.appendingPathComponent("Recovery \(index).vst3", isDirectory: true)
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: false)
            return try Candidate(bundle.path)
        }
        model.history = [try Vault(layout).stage(candidates, owners: { _ in [] })]
        let installers = ShelfModel(store: ShelfStore(locations: .init(downloads: downloads,
                                       stateDirectory: root.appendingPathComponent("Installers"))))
        guard await installers.readSnapshot(), installers.visibleRows.count == 1_500 else {
            throw ShelfError("The installer fixture did not load 1,500 rows.")
        }
        targetCounts = [.library: 3_600, .installers: 1_500, .receipts: 420, .vault: 72, .snapshots: 1_800]
        if idleSeconds != nil {
            let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
            pressureSource = source
            source.setEventHandler { [weak self] in
                guard let self, let events = self.pressureSource?.data else { return }
                self.pressureEvents.append(PressureEvent(elapsedSeconds: CACurrentMediaTime() - began,
                    warning: events.contains(.warning), critical: events.contains(.critical)))
            }
            source.resume()
            memorySamples.append(try memorySample(stage: "fixtures-loaded", began: began))
        }
        let host = NSHostingView(rootView: MainView().environment(model).environmentObject(installers)
            .defaultAppStorage(defaults).environment(\.shelfMotionOverride, false)
            .environment(\.locale, Locale(identifier: "zh_CN")))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 740),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        self.window = window
        window.isReleasedWhenClosed = false
        window.title = "PluginShelf navigation benchmark"
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        try await Task.sleep(for: .milliseconds(400))
        let points = try idleSeconds == nil ? navigationPoints(in: host) : nil
        let link = window.displayLink(target: self, selector: #selector(frame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        displayLink = link
        link.add(to: .main, forMode: .common)
        try await Task.sleep(for: .milliseconds(340))
        guard ticks.count > 5 else { throw ShelfError("The window received no display callbacks.") }
        let initial = try memorySample(stage: "initial-page", began: began)
        if idleSeconds != nil { memorySamples.append(initial) }

        for page in [Page.installers, .receipts, .vault, .snapshots, .library] {
            try navigate(page, at: points, scenario: "first")
            try await Task.sleep(for: .milliseconds(360))
            if idleSeconds != nil { memorySamples.append(try memorySample(stage: "first-visit", began: began)) }
        }
        if idleSeconds != nil { memorySamples.append(try memorySample(stage: "all-pages-visited", began: began)) }
        let route: [Page] = [.installers, .library, .receipts, .installers, .snapshots, .library, .vault, .installers, .library, .receipts]
        for round in 1...rounds {
            for page in route {
                try navigate(page, at: points, scenario: "steady")
                try await Task.sleep(for: .milliseconds(325))
            }
            if idleSeconds != nil { memorySamples.append(try memorySample(stage: "steady-round-\(round)", began: began)) }
        }
        for round in 1...rounds {
            for page in route {
                try navigate(page, at: points, scenario: "rapid")
                try await Task.sleep(for: .milliseconds(40))
            }
            try await Task.sleep(for: .milliseconds(320))
            if idleSeconds != nil { memorySamples.append(try memorySample(stage: "rapid-round-\(round)", began: began)) }
        }
        if ProcessInfo.processInfo.environment["PLUGIN_SHELF_NAVIGATION_DWELL"] == "1" {
            let readingRoute: [Page] = [.library, .receipts, .library, .receipts,
                                        .installers, .receipts, .installers, .receipts]
            try await Task.sleep(for: .milliseconds(1_150))
            for page in readingRoute {
                try navigate(page, at: points, scenario: "dwell")
                try await Task.sleep(for: .milliseconds(1_150))
            }
        }
        if idleSeconds != nil, ProcessInfo.processInfo.environment["PLUGIN_SHELF_MEMORY_ALTERNATE"] == "1" {
            for pair in 1...25 {
                for page in [Page.library, .receipts] {
                    try navigate(page, at: points, scenario: "alternate")
                    try await Task.sleep(for: .milliseconds(220))
                }
                if pair.isMultiple(of: 5) {
                    memorySamples.append(try memorySample(stage: "alternate-pair-\(pair)", began: began))
                }
            }
        }
        let unconfirmed = actions.filter { $0.scenario != "rapid" && $0.readyMs == nil }
        guard unconfirmed.isEmpty, actions.allSatisfy(\.delivered), actions.last?.readyMs != nil else {
            throw ShelfError("Unconfirmed navigation or missing table: \(unconfirmed.map(\.page)). Last route: \(model.page.rawValue).")
        }
        let memoryProfile: MemoryProfile?
        if let idleSeconds {
            link.isPaused = true
            for second in 1...idleSeconds {
                try await Task.sleep(for: .seconds(1))
                memorySamples.append(try memorySample(stage: "idle-\(second)s", began: began))
            }
            memoryProfile = MemoryProfile(input: "programmatic route", idleSeconds: idleSeconds, samples: memorySamples,
                                          pressureEvents: pressureEvents)
        } else {
            memoryProfile = nil
        }
        let result = Result(actions: actions, ticks: ticks, windowWidth: host.bounds.width, windowHeight: host.bounds.height,
                            initialFootprintBytes: initial.physicalFootprintBytes,
                            finalFootprintBytes: try memorySample(stage: "final", began: began).physicalFootprintBytes,
                            memoryProfile: memoryProfile)
        let encoder = JSONEncoder()
        try encoder.encode(result).write(to: output, options: .atomic)
    }

    private struct Result: Codable {
        let actions: [Action]
        let ticks: [Tick]
        let windowWidth: Double
        let windowHeight: Double
        let initialFootprintBytes: UInt64
        let finalFootprintBytes: UInt64
        let memoryProfile: MemoryProfile?
    }

    private func memorySample(stage: String, began: Double) throws -> MemorySample {
        var info = task_vm_info_data_t()
        let capacity = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { throw ShelfError("Unable to measure navigation process memory.") }
        let tables = window?.contentView.map { countTables(in: $0) } ?? (0, 0)
        return MemorySample(stage: stage, page: window == nil ? nil : model?.page.rawValue,
                            elapsedSeconds: CACurrentMediaTime() - began, physicalFootprintBytes: info.phys_footprint,
                            residentBytes: info.resident_size, visibleTables: tables.0, hiddenTables: tables.1)
    }

    private func countTables(in view: NSView, ancestorHidden: Bool = false) -> (visible: Int, hidden: Int) {
        let hidden = ancestorHidden || view.isHidden || view.alphaValue <= 0.001
        if view is NSTableView { return hidden ? (0, 1) : (1, 0) }
        return view.subviews.reduce(into: (visible: 0, hidden: 0)) { counts, child in
            let nested = countTables(in: child, ancestorHidden: hidden)
            counts.visible += nested.visible
            counts.hidden += nested.hidden
        }
    }

    @objc private func frame(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        ticks.append(Tick(callback: now, displayTime: link.timestamp,
                          refreshInterval: link.targetTimestamp - link.timestamp))
        guard let page = activePage, model?.page == page, let window, let host = window.contentView,
              let rows = targetCounts[page], hasVisibleTable(in: host, window: window, rows: rows),
              let index = actions.indices.last else { return }
        actions[index].readyMs = (now - actions[index].input) * 1_000
        activePage = nil
    }

    private func hasVisibleTable(in view: NSView, window: NSWindow, rows: Int) -> Bool {
        guard !view.isHidden, view.alphaValue > 0.001 else { return false }
        if let table = view as? NSTableView {
            let visibleRows = table.rows(in: table.visibleRect)
            return table.window === window && table.numberOfRows == rows && visibleRows.length > 0
                && table.rowView(atRow: visibleRows.location, makeIfNecessary: false) != nil
        }
        return view.subviews.contains { hasVisibleTable(in: $0, window: window, rows: rows) }
    }

    private func navigate(_ page: Page, at points: [Page: CGPoint]?, scenario: String) throws {
        guard let window, let model, page != model.page else {
            throw ShelfError("Cannot dispatch navigation to \(page.rawValue).")
        }
        let began = CACurrentMediaTime()
        if let points {
            guard let point = points[page] else { throw ShelfError("No sidebar location for \(page.rawValue).") }
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: actions.count + 1, clickCount: 1,
                    pressure: type == .leftMouseDown ? 1 : 0) else { throw ShelfError("Could not create mouse event.") }
                window.sendEvent(event)
            }
        } else {
            model.page = page
        }
        actions.append(Action(scenario: scenario, page: page.rawValue, input: began,
            dispatchMs: (CACurrentMediaTime() - began) * 1_000, delivered: model.page == page))
        activePage = page
    }

    private func navigationPoints(in host: NSView) throws -> [Page: CGPoint] {
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw ShelfError("No test window bitmap.") }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let image = bitmap.cgImage else { throw ShelfError("No image for sidebar calibration.") }
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        let labels = (request.results ?? []).filter { $0.boundingBox.midX * host.bounds.width < 174 }
            .compactMap { $0.topCandidates(1).first }
        return try Dictionary(uniqueKeysWithValues: Page.allCases.map { page in
            guard let candidate = labels.first(where: { $0.string.filter { !$0.isWhitespace }.hasSuffix(page.rawValue) }),
                  let box = try candidate.boundingBox(for: candidate.string.startIndex..<candidate.string.endIndex)?.boundingBox else {
                throw ShelfError("Could not locate sidebar button \(page.rawValue). Read \(labels.map(\.string)).")
            }
            let point = host.convert(CGPoint(x: host.bounds.width * box.midX,
                y: host.bounds.height * (host.isFlipped ? 1 - box.midY : box.midY)), to: nil)
            return (page, point)
        })
    }
}
