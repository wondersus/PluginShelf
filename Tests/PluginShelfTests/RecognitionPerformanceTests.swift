import Combine
import Foundation
import InstallerShelfCore
import InstallerShelfWorkflow
import Testing

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["PLUGIN_SHELF_PERFORMANCE"] == "1"), .timeLimit(.minutes(1)))
func performanceRecognitionWithPackageAndZIPPayloads() async throws {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent("shelf-payload-benchmark-" + UUID().uuidString)
        .resolvingSymlinksInPath()
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: directory) }
    let downloads = directory.appendingPathComponent("Downloads")
    try files.createDirectory(at: downloads, withIntermediateDirectories: false)
    let fixture = Task.detached {
        func run(_ executable: String, _ arguments: [String], in directory: URL) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.currentDirectoryURL = directory
            process.standardOutput = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
        }

        func package(_ title: String, file: String) throws -> URL {
            let root = directory.appendingPathComponent(title)
            let document = root.appendingPathComponent(file)
            try files.createDirectory(at: document.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("Synthetic read-only benchmark fixture".utf8).write(to: document)
            let output = directory.appendingPathComponent(title + ".pkg")
            try run("/usr/bin/pkgbuild", ["--root", root.path, "--identifier", "test.shelf." + title,
                                         "--version", "1.0", "--install-location", "/", output.path], in: directory)
            return output
        }
        let audio = try package("Audio", file: "Library/Audio/Plug-Ins/VST3/Delay.vst3/Contents/MacOS/Delay")
        let ordinary = try package("Ordinary", file: "Applications/Editor.app/Contents/MacOS/Editor")
        let zipped = directory.appendingPathComponent("Delivery.zip")
        try run("/usr/bin/zip", ["-q", zipped.path, audio.lastPathComponent], in: directory)
        for index in 0..<12 {
            try files.copyItem(at: audio, to: downloads.appendingPathComponent("Edition \(index).pkg"))
            try files.copyItem(at: ordinary, to: downloads.appendingPathComponent("Editor \(index).pkg"))
            try files.copyItem(at: zipped, to: downloads.appendingPathComponent("Delivery \(index).zip"))
        }
    }
    try await fixture.value

    func measure(_ model: ShelfModel) async throws -> UInt64 {
        let start = DispatchTime.now().uptimeNanoseconds
        model.startPluginRecognition()
        let report = try #require(model.recognitionReport)
        for await _ in report.$phase.values {
            if !report.isRunning { break }
        }
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        try #require(report.phase == .complete)
        #expect(report.completed == 36 && report.groups[.confirmed]?.count == 24 && report.groups[.notFound]?.count == 12)
        #expect(report.groups[.confirmed]?.allSatisfy { $0.inspection.formats == ["VST3"] } == true)
        return elapsed
    }

    var cold: [UInt64] = [], repeated: [UInt64] = []
    for index in 0..<6 {
        let store = ShelfStore(locations: ShelfLocations(downloads: downloads, stateDirectory: directory.appendingPathComponent("State")))
        let model = ShelfModel(store: store)
        let first = try await measure(model)
        let second = try await measure(model)
        if index > 0 {
            cold.append(first)
            repeated.append(second)
        }
    }
    print("SHELF_PERF\trecognition.pkg-zip.36\t180\t" + cold.map(String.init).joined(separator: ","))
    print("SHELF_PERF\trecognition.repeated-pkg-zip.36\t180\t" + repeated.map(String.init).joined(separator: ","))
}
